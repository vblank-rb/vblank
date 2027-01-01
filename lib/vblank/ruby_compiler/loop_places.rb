# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What the number of a `repeat` is known to be while its block runs, so a read of an Array at it needs no test.
    #
    # Ruby gives nil for a place outside an Array, so a read at a place the build knows nothing about tests the
    # place first: that it is not below 0 (a negative place counts from the end) and not past the size. A
    # `repeat` goes round a number of times, and its number is 0 or more and below that count, so the first test is
    # never needed. Where the count is the size of the Array read, as in `repeat(xs.length) { |i| xs[i] }`, the
    # second is never needed either, unless the block takes items out of the Array.
    #
    # ### Checked after the block, not before
    #
    # The proof holds only while the block leaves alone what it rests on: the loop's own number, the variables
    # that the count reads, and the Array's size. The block is built first, on the assumption that it does. Then
    # the statements it made are read, and where one writes any of those, the loop is noted (Places::UnprovenLoop)
    # and the game is built again with no proof for that loop. A routine called from the block may do the same
    # unseen, so a `call` in the block is taken as writing them.
    #
    # The proofs are a shortcut (`:loop_places`), so with that shortcut off the loop is built plain.
    #
    # Method: array bounds check elimination. Ours solves no inequalities between variables, as ABCD
    # (Bodik and others, 2000) does: it reads one `repeat`'s shape, and checks its block after.
    module LoopPlaces
      # The statements of a loop's block that change the size of the list +name+, apart from one that sets an item.
      RESHAPING_KINDS = %i[list_drop list_push list_new list_fill list_copy list_pack].freeze

      # The place the loop's number is read at in a proof of +index+: the loop's number is below the size
      # +count+ (a node), or below nothing known.
      Inside = Data.define(:count)

      # The number of the loop counting in +at+, a played whole number, has the count +count+. Runs the block of
      # the loop with what is known of the number, and notes the loop if the block breaks what the proof rests on.
      def with_loop_places(count, at)
        return yield unless at.is_a?(DSL::Value) && at.node.kind == :var_ref && !count.is_a?(DSL::Condition) && !(count.is_a?(DSL::Value) && count.fraction?)

        index = at.node.name
        below = shortcuts.proved(:loop_places) { loop_places_below(index, count) }
        return yield unless below

        inside = loop_places_inside(index, count)
        counting_below(index, below) do
          @ruby_compiler_places_inside[index] = Inside.new(inside) if inside
          begin
            yield
          ensure
            @ruby_compiler_places_inside.delete(index)
          end
        end
        note_loop_unproven(index, inside)
      end

      # Is +given+, the number of a loop whose count is the size of the Array +size+ (a number), a place inside it?
      def place_inside?(given, size)
        return false unless given.is_a?(DSL::Value) && given.node.kind == :var_ref && size.is_a?(DSL::Value)

        inside = @ruby_compiler_places_inside[given.node.name] or return false
        shortcuts.proved(:loop_places) { inside.count.same_shape?(size.node) } ? true : false
      end

      private

      # How far below a loop's number is: the count where it is a number the build knows, and else the biggest number
      # a place holds, which still says the number is not negative.
      def loop_places_below(index, count)
        return nil if @ruby_compiler_places.known?(Places::UnprovenLoop.new(index: index, proof: :below))

        count.is_a?(Integer) ? count : PerFrameVerbs::FIRST_NUMBER_PAST_INT32
      end

      # The node counting the loop, where it is the size of an Array: a list's length, or the size cell of a row.
      def loop_places_inside(index, count)
        return nil if @ruby_compiler_places.known?(Places::UnprovenLoop.new(index: index, proof: :inside))
        return nil unless count.is_a?(DSL::Value) && %i[list_len list_get].include?(count.node.kind)

        count.node.copy
      end

      # Notes the loop just built if its statements write what its proofs rest on.
      def note_loop_unproven(index, inside)
        repeat_node = @container_stack.last
        return unless repeat_node&.kind == :repeat

        written = repeat_node.children.flat_map { |child| child.walk.to_a }
        if written.any? { |node| node.attrs[:var] == index }
          @ruby_compiler_places.note_found(Places::UnprovenLoop.new(index: index, proof: :below))
          @ruby_compiler_places.note_found(Places::UnprovenLoop.new(index: index, proof: :inside))
        elsif inside && written.any? { |node| breaks_size?(node, inside) }
          @ruby_compiler_places.note_found(Places::UnprovenLoop.new(index: index, proof: :inside))
        end
      end

      # Does +node+ write the variables the count reads, take items out of the list it counts, call
      # a routine, or wait? A `once_a_frame` block runs while the game waits, and what it takes out
      # is not among the loop's statements.
      def breaks_size?(node, count)
        return true if node.kind == :call || IR::Backends::LoweringPlan::FRAME_ENDING_KINDS.include?(node.kind)
        return true if node.attrs.key?(:var) && count.walk.to_a.any? { |read| read.kind == :var_ref && read.name == node.attrs[:var] }

        list = count.attrs[:name]
        return true if RESHAPING_KINDS.include?(node.kind) && [node.attrs[:name], node.attrs[:into]].include?(list)

        node.kind == :list_set && node.attrs[:name] == list && may_set_size_cell?(node.attrs[:index], count)
      end

      # May +index+, the place a `list_set` writes, be the size cell +count+ reads? One Array can go
      # by two names, so only two places written as numbers that differ are known to be two cells.
      def may_set_size_cell?(index, count)
        offset = count.attrs[:index] or return false

        !(index.kind == :int && offset.kind == :int && index.value != offset.value)
      end
    end
  end
end
