# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Leaving a method or a block part way, on a test the game makes, mixed into Walk: `return`
    # under such a test in a game object's method, and `next` under one in a block of per-frame
    # code, which ends the block's pass as Ruby's `next` does.
    #
    # Under a known test the walk just stops walking the path: the lines after it never run, so
    # nothing is recorded for them. Under a played test the game decides, so the way out is a flag
    # of the method's or block's own, false where it starts and set where the game leaves. Every
    # line the walk meets after a line that may have set it runs only while it is false (#walk_lines),
    # and a method's answer is a variable each way out writes: the value `return` gives, or the
    # method's last line where it ran to the end.
    #
    # A way out inside a loop the game runs sets the flag and breaks out of that loop, and each
    # loop around it breaks too, where its body's line holding the inner loop left the flag set
    # (#break_on_exit_flag). A known loop around the way out is walked as the game's, since a
    # round after the one that left must not run.
    module Exits
      # The way out of one walk of a method or block: where it starts (a statement mark, for the
      # flag's start), and, once a played test may leave, the flag and the answer kept.
      class Exit
        attr_reader :start, :kind
        attr_accessor :flag, :answer, :taken

        # +kind+ is :method or :block.
        def initialize(start, kind)
          @start = start
          @kind = kind
          @flag = nil
          @answer = nil
          @taken = 0
        end
      end

      private

      # Runs the block as the walk of a method (+kind+ :method) or block (:block) that a played
      # test may leave. Gives the block's answer, or the answer every way out wrote.
      def leaving_on_played_tests(kind)
        @exit = Exit.new(@builder.statement_mark, kind)
        answer = yield
        return answer unless @exit.flag && kind == :method
        return nil unless @answer_wanted

        refuse_not_built!(@found.node, "A method that leaves early without a value") unless @exit.answer
        @exit.answer.read
      end

      # Leaves the method or block at +node+ under a played test: the flag set, +answer+ kept for
      # a method, and the path ends (Stopped). Under a known test the path just ends.
      def leave!(node, word, answer = nil)
        raise Stopped unless @played_depth.positive?

        refuse_leaving_verb_block!(node, word)
        known = @loops.find { |frame| !frame.played && @played_depth > frame.depth }
        raise Loops::PlayedJump, known if known

        exit = @exit
        exit.flag ||= @builder.record_at(exit.start) { Kinds::Variable.made(@builder, :left, false, place(node)) }
        keep_exit_answer(node, answer) if exit.kind == :method && @answer_wanted
        exit.flag.write(true, place(node))
        # The innermost loop the game runs is left: a known loop inside it writes no loop of its own.
        @builder.record_loop_jump(:break) if @loops.any? { |frame| frame.played == true }
        exit.taken += 1
        raise Stopped
      end

      # A verb's block (`every`, `after`) is run by the game on its own, and no break leaves it.
      def refuse_leaving_verb_block!(node, word)
        return unless @loops.any? { |frame| frame.played == :verb }

        refuse_not_built!(node, "`#{word}` inside a verb's block, under a test the game makes,")
      end

      # After a line of a loop's body that may have left the method or block: the loop breaks
      # where the flag is set, so no round runs after the one that left.
      def break_on_exit_flag
        @exit.flag.read.open_branch
        begin
          @builder.record_loop_jump(:break)
        ensure
          @builder.close_branch
        end
      end

      def keep_exit_answer(node, answer)
        return if answer.equal?(Loops::ENDS_BY_LEAVING)

        refuse_not_built!(node, "A `return` with no value, under a test the game makes,") if answer.nil?
        return @exit.answer.write(answer, place(node)) if @exit.answer

        @exit.answer = Kinds::Variable.made(@builder, :answer, answer, place(node))
      end

      # The lines +lines+ walked in turn, the last for its value where +wanted+. A line after one
      # that may have left runs only while the flag says the game has not (#guarded_lines).
      def walk_lines(lines, wanted)
        lines.each_with_index do |line, at|
          last = at == lines.size - 1
          taken = @exit&.taken
          given = last && wanted ? value(line) : statement(line)
          left = @exit && @exit.taken != taken
          break_on_exit_flag if left && @loops.last&.played == true
          return guarded_lines(lines.drop(at + 1), wanted) if left && !last
          return guarded_answer(line, given) if left && wanted
          return given if last
        end
        nil
      end

      # +lines+ walked where the game has not left: in a branch on the flag, its locals made
      # variables first, a local made in it unset after, and a method's answer written there from
      # the last line where +wanted+.
      def guarded_lines(lines, wanted)
        promote_written!(lines.first, *lines)
        scope = @scopes.last
        before = scope.keys
        unset = unset_locals
        (!@exit.flag.read).open_branch
        made = recorded_side(scope, before) do
          taken = @exit.taken
          given = walk_lines(lines, wanted)
          keep_exit_answer(lines.last, given) if wanted && @exit.kind == :method && @exit.taken == taken
        end
        unset_again(unset)
        merge_made(scope, made, [])
        nil
      end

      # A method's last line was one that may leave: its answer kept where the game did not.
      def guarded_answer(line, given)
        return given unless @exit.kind == :method

        (!@exit.flag.read).open_branch
        begin
          keep_exit_answer(line, given)
        ensure
          @builder.close_branch
        end
        nil
      end
    end
  end
end
