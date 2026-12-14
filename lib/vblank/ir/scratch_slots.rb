# frozen_string_literal: true

module VBlank
  module IR
    # The numbers the build keeps for itself that can share a place in a console's memory.
    #
    # A game's own variables each keep a place for the whole game. The numbers the build makes up
    # for one job, a `repeat`'s index, the copies the plain Ruby compiler and the text verbs work
    # in, and the count and limit a loop's lowering keeps, are each needed only for a moment, and
    # two of them that are never alive at the same moment can have one place between them. This says
    # which can, from the program alone, so every console's lowering can ask; the lowering only
    # gives a member the address of the name it shares with, and the program keeps every name, so
    # every answer a game computes stays as it was. The proof is IR::SharedSlots's: every read comes
    # after a set on every path, and a routine's numbers are shared with another's only where
    # neither can run while the other is alive.
    #
    # A number is kept apart where nothing proves it: one a timer's handler or a bend names, one the
    # lowering says is read later than its line (+apart+, what a console places at the end of a
    # pass), one held in a structure beside the statements (a walk's variables), and one of a loop
    # in a routine a frame boundary can run again while it is running.
    module ScratchSlots
      module_function

      # {name => the name whose place it takes} for those of +names+ the program keeps that are the
      # build's own and can share. Only names that +bytes+ answers alike share, the bytes a place
      # takes. +apart+ are names the lowering keeps places of their own for.
      def variable_places(program, names, apart: Set.new, &bytes)
        outside = UnneededCopies.names_outside_main_flow(program)
        return {} if outside.nil?

        momentary = momentary_names(program, names.to_set)
        candidates = momentary - outside - apart - names_held_in_data(program)
        scan = SharedSlots::Scan.new(candidates, places_only: true)
        scan.run(program)
        SharedSlots.renames_across_routines(scan, &bytes)
      end

      # {repeat node (compared by identity) => a number naming the place its loop's numbers take}
      # for each loop that shares a place with another, itself the one of the loop first in the
      # program: two loops that can be running at once never have the same number. +apart_in+: the
      # routines a frame boundary can call while a call of them is going.
      def loop_places(program, apart_in: [])
        scan = SharedSlots::Scan.new(Set.new)
        scan.run(program)
        apart = loops_apart(program, apart_in)
        loops = scan.loops_by_line
        spans = scan.loop_spans.reject { |span| apart.include?(loops.fetch(span.name)) }
        nesting = SharedSlots::Nesting.of(program)
        renames = SharedSlots.span_renames(scan, spans, nesting) { |_line| :loop }
        spans.each_with_object({}.compare_by_identity) do |span, places|
          places[loops.fetch(span.name)] = renames.fetch(span.name, span.name)
        end
      end

      # The names of +names+ that are the build's own: its hidden copies, and the indexes it named
      # for the loops that are not walks of a pool, whose variables a lowering keeps a way of its
      # own. An index the game named keeps its place, so it can be read by name.
      def momentary_names(program, names)
        loops = program.walk.select { |node| node.kind == :repeat && node.pool_walk.nil? }
        indexes = loops.filter_map(&:index).select { |index| index.start_with?("__") }.to_set
        kept = Build::KEPT_VARIABLE_PREFIX
        names.select { |name| name.start_with?(kept) || indexes.include?(name) }.to_set
      end

      # The names held inside a structure that is not a statement, of the program or any node:
      # nothing here reads what such a structure does with them.
      def names_held_in_data(program)
        program.walk.each_with_object(Set.new) do |node, found|
          node.attrs.each_value { |held| add_held_names(held, found, held_in_data: false) }
        end
      end

      def add_held_names(held, found, held_in_data:)
        case held
        when Symbol then found << held if held_in_data
        when Array, Set
          held.each { |inside| add_held_names(inside, found, held_in_data: held_in_data) }
        when Hash then add_data_names(held.to_a.flatten(1), found)
        when Data then add_data_names(held.to_h.values, found)
        when Struct then add_data_names(held.to_a, found)
        end
      end

      def add_data_names(parts, found)
        parts.each { |part| add_held_names(part, found, held_in_data: true) }
      end

      # The `repeat`s that keep places of their own: in a timer's handler or a bend or a routine one
      # of those calls, or in one of +apart_in+.
      def loops_apart(program, apart_in)
        handlers = program.walk.select { |node| UnneededCopies::HANDLER_KINDS.include?(node.kind) }
        called = Reach.routines_called_from(program, handlers).to_set | apart_in.to_set
        routines = program.walk.select { |node| node.kind == :func && called.include?(node.name) }
        (handlers + routines).each_with_object(Set.new.compare_by_identity) do |holder, loops|
          holder.walk { |node| loops << node if node.kind == :repeat }
        end
      end
    end
  end
end
