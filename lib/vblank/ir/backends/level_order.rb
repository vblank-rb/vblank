# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Which levels follow each other in a program read a level at a time, and which of two sides
      # of a shared room each takes, so that two in a row take opposite ones where they can.
      #
      # A level follows another where the other's code sets a variable that picks scenes to its
      # number. Where no level's code shows that, the levels are taken to follow in their order.
      class LevelOrder
        # +levels+ is each level's scene routine by its entry, in the order of the levels' numbers.
        def initialize(program, levels)
          @entries = levels.keys
          shown = transitions(program, levels)
          @pairs = shown.empty? ? @entries.each_cons(2).to_a : shown
          @sides = sides_by_pairs
        end

        # The pairs of entries of levels that follow each other.
        attr_reader :pairs

        # 0 or 1: the side of the room the level +entry+ takes.
        def side(entry) = @sides.fetch(entry)

        private

        def transitions(program, levels)
          picks = program.walk.select { |node| node.kind == :case }
                         .group_by(&:var).transform_values { |cases| cases.flat_map(&:clauses).to_h }
          funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
          entry_of = levels.invert
          levels.flat_map do |entry, scene|
            code = [scene, *Reach.routines_called_from(program, [funcs.fetch(scene)])].uniq.map { |name| funcs.fetch(name) }
            code.flat_map { |routine| routine.walk.to_a }.filter_map do |node|
              next unless node.kind == :set && node.value.kind == :int

              following = entry_of[picks.fetch(node.var, {})[node.value.value]]
              [entry, following].sort_by { @entries.index(_1) } if following && following != entry
            end
          end.uniq
        end

        # Each group of levels that follow each other coloured in turn from its first, which takes
        # the side its place in the order gives. Where a group cannot be coloured with two, the
        # levels that share a side there share it.
        def sides_by_pairs
          sides = {}
          @entries.each_with_index do |root, at|
            next if sides.key?(root)

            sides[root] = at % 2
            waiting = [root]
            until waiting.empty?
              entry = waiting.shift
              @pairs.each do |pair|
                next unless pair.include?(entry)

                other = pair.first == entry ? pair.last : pair.first
                next if sides.key?(other)

                sides[other] = 1 - sides[entry]
                waiting << other
              end
            end
          end
          sides
        end
      end
    end
  end
end
