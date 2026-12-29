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
    #
    # A way out inside an expression (`@n += (v > 2 ? (return 4) : 5)`, `if v > 2 && (return 4)`) leaves
    # before the rest of its line. Such a line, where no loop the game runs is around it, is put in a loop
    # of one round, which the way out breaks out of (#leaving_line), so nothing of it runs after. Inside a
    # loop, the break out of that does the same, and a loop inside an expression is followed by a break out
    # of what is around it (#leaving_loop). Which lines these are is read from the tree.
    module Exits
      # The way out of one walk of a method or block: where it starts (a statement mark, for the
      # flag's start), and, once a played test may leave, the flag and the answer kept.
      class Exit
        attr_reader :start, :kind
        attr_accessor :flag, :answer, :taken, :handle_answer, :handle_place, :handles

        # +kind+ is :method or :block.
        def initialize(start, kind)
          @start = start
          @kind = kind
          @flag = nil
          @answer = nil
          @handle_answer = nil
          @handle_place = nil
          @handles = []
          @taken = 0
        end
      end

      private

      # Runs the block as the walk of a method (+kind+ :method) or block (:block) that a played
      # test may leave. Gives the block's answer, or the answer every way out wrote.
      def leaving_on_played_tests(kind)
        @exit = Exit.new(@builder.statement_mark, kind)
        # Worked out from the method's tree alone, so once for a build however many calls walk it.
        body = body_lines(@found.node)
        @places_in_expressions = Source.remembered(:places_in_expressions, body) { expression_places(body) }
        answer =
          begin
            yield
          rescue Stopped
            # Every path ended here. One that left goes on after the method.
            raise unless @exit.flag && kind == :method

            ENDED
          end
        return answer unless @exit.flag && kind == :method
        return nil unless @answer_wanted

        @exit.answer.nil? ? @exit.handle_answer : @exit.answer.read
      end

      # What a method gives where every path through it left or stopped.
      ENDED = Object.new.freeze

      # Leaves the method or block at +node+ under a played test: the flag set, +answer+ kept for
      # a method, and the path ends (Stopped). Under a known test the path just ends, but where another
      # path has left already.
      def leave!(node, word, answer = nil)
        raise Stopped unless @played_depth.positive? || @exit.taken.positive?

        refuse_leaving_verb_block!(node, word)
        known = @loops.find { |frame| !frame.played && @played_depth > frame.depth }
        raise Loops::PlayedJump, known if known

        exit = @exit
        exit.flag ||= @builder.record_at(exit.start) { Kinds::Variable.made(@builder, :left, false, place(node)) }
        keep_exit_answer(node, answer) if exit.kind == :method && @answer_wanted
        exit.flag.write(true, place(node))
        # The innermost loop the game runs is left: a known loop inside it writes no loop of its own.
        @builder.record_loop_jump(:break) if in_loop_to_leave?
        exit.taken += 1
        raise Stopped
      end

      # A verb's block (`every`, `after`) is run by the game on its own, and no break leaves it.
      def refuse_leaving_verb_block!(node, word)
        return unless @loops.any? { |frame| frame.played == :verb }

        refuse_not_built!(node, "`#{word}` inside a verb's block, under a test the game makes,")
      end

      # Is the walk in a loop the game runs, or in a line that leaves part way (#leaving_line), which
      # leaving breaks out of?
      def in_loop_to_leave? = @leaving_lines.positive? || @loops.any? { |frame| frame.played == true }

      # Where the loop or the line the walk is in may have left the method or block: it breaks where the
      # flag is set, so nothing after runs.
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

        refuse_object_given_back!(node, answer)
        return write_handle_answer(@exit.answer, answer, node) if @exit.answer
        return keep_handle_answer(node, answer) if answer_handle?(answer) && !kept_handle_picked?(answer, place(node))

        beside_handle = @exit.handle_answer && (answer.nil? || picked_handle?(answer))
        return note_answer_picked(node, answer) if beside_handle && handles_nameable?(@exit.handles)

        @exit.answer = Kinds::Variable.made(@builder, :answer, answer, place(node))
        write_nil_until_made(@exit.answer, answer, node)
      end

      # Is +answer+ a handle setup made and the game never makes again (the game's light), which no
      # place holds? Every way out of the method must give the very same one.
      def answer_handle?(answer) = Kinds.read_only_handle?(answer) || answer.is_a?(DSL::Spotlight)

      # A method that gives a different handle on a different pass gives one of several: the game
      # keeps the number of the handle (ChoiceVariable) from the next build on. Where a handle
      # cannot be named from one build to the next, it is refused.
      def keep_handle_answer(node, answer)
        kept = @exit.handle_answer
        unless kept.nil? || kept.equal?(answer)
          refuse_not_built!(node, "A method that gives a different handle on a different pass,") unless handles_nameable?([*@exit.handles, answer])

          note_answer_picked(node, answer)
        end
        @exit.handle_place ||= place(node)
        @exit.handles << answer unless @exit.handles.any? { |each| each.equal?(answer) }
        @exit.handle_answer = answer
      end

      # Is +answer+ one of several handles, or that or nil?
      def picked_handle?(answer) = choice?(answer) || (or_nil?(answer) && !answer.choice.nil?)

      # The method gives +answer+, a handle, nil or one of several, where another way out gave one
      # of the handles kept so far: from the next build on its answer is a variable that holds
      # either. This build goes on with the handle.
      def note_answer_picked(node, answer)
        site = @builder.variable_site(:answer, @exit.handle_place)
        [*@exit.handles, answer].each { |each| @builder.choices.note_given(site, each, place(node)) }
        @builder.choices.note_undecided(site)
        @builder.choices.note_choice_found(site)
        @builder.note_or_nil(site) if answer.nil? || or_nil?(answer)
      end

      # Is +answer+ a handle of a method whose answers a build before found to be several?
      def kept_handle_picked?(answer, place)
        Kinds.read_only_handle?(answer) && @builder.choices.choice?(@builder.variable_site(:answer, place))
      end

      def handles_nameable?(handles)
        handles.all? { |each| Kinds.read_only_handle?(each) && @builder.compiled_places.part_key(each) }
      end

      # The lines of +node+ walked in turn, the last for its value where +wanted+. A line after one
      # that may have left runs only while the flag says the game has not (#guarded_lines).
      def walk_lines(node, wanted)
        lines = node.body
        return expression_lines(lines, wanted) if @places_in_expressions&.key?(node)

        around = @statement_walked
        lines.each_with_index do |line, at|
          last = at == lines.size - 1
          taken = @exit&.taken
          @statement_walked = line
          given = @builder.at_source(line_source(line)) { leaving_line(line) { last && wanted ? value(line) : line_statement(line) } }
          @statement_walked = around
          left = @exit && @exit.taken != taken
          break_on_exit_flag if left && @loops.last&.played == true
          return guarded_lines(node, lines.drop(at + 1), wanted) if left && !last
          return guarded_answer(node, line, given) if left && wanted
          return given if last
        end
      end

      # +line+, a statement of a game block or method, walked. What stops its walk is kept, and the lines after are
      # walked (PerFrameVerbs#keeping_walk_error), but where a loop walked round by round may wait for what the line
      # does, or inside a walk whose refusal must reach the code around it whole (PerFrameVerbs#walking_whole). A call
      # too deep goes on to the walk around: kept here, a method that calls itself twice would be walked again at
      # every depth.
      def line_statement(line)
        return @builder.nil_slice.walking_line { statement(line) } if library_walk? || @exit.nil? || !@loops.all?(&:played) || !@builder.lines_left_out?

        rewriting = lambda do |error|
          cut_where_code_is_stale(
            with_rewrite(error, @found, @self, @call_node, @caller_self, @caller_root), line
          )
        end
        left_out = @builder.keeping_walk_error(passing: Refused::TooDeep, rewriting: rewriting) do
          @builder.nil_slice.walking_line { statement(line) }
        end
        note_locals_left_out(line) if left_out
      end

      # +error+, or the refusal with no code in its words where the walk stopped before code of
      # +line+, or of a method the error left, that may change a place the code reads. Only the
      # calls from the one the code is printed at outward count: what comes after a call inside
      # that method is part of the answer it gives.
      def cut_where_code_is_stale(error, line)
        return error unless error.is_a?(Refused) && error.prints_code?

        left = error.calls_left.drop(error.fix_level)
        left.each_with_index do |inner, at|
          own = at == left.size - 1 && RefusalUnwalked.same_node?(inner.root, @found.node)
          next if RefusalRewrite.quiet_root?(inner.caller_self, inner.root, inner.file)

          scope = own ? line : inner.root
          risky = RefusalUnwalked.risky_nodes(scope, inner.call, fix_reads: error.fix_reads)
          next if RefusalRewrite.quiet_later?(inner.caller_self, risky, error.fix_reads, inner.root,
                                              inner.file)

          change = risky.first
          return cut_short_after(error, inner, change, scope) if change
        end
        error
      end

      def cut_short_after(error, inner, change, scope)
        statement = RefusalUnwalked.statement_of(scope, inner.call)
        place = "#{File.basename(inner.file)}:#{inner.call.location.start_line}"
        error.cut_short(place: place, call_text: inner.call.slice.lines.first.strip,
                        after_text: RefusalUnwalked.text_of(change),
                        before_text: statement.slice.lines.first.strip,
                        hoistable: RefusalUnwalked.hoistable?(scope, inner.call))
      end

      # +line+ was left out: what reads a local it would have set first is left out too.
      def note_locals_left_out(line)
        local_writes(line).each do |depth, name|
          (@locals_left_out[pass_scope(depth)] ||= []) << name if pass_local?(depth) && !pass_scope(depth).key?(name)
        end
      end

      def refuse_local_left_out!(node, scope, name)
        return unless @locals_left_out.fetch(scope, []).include?(name)

        raise Refused::LeftOut.not_built_yet(place(node), "`#{name}`, which a line that cannot run sets,")
      end

      # +lines+ inside an expression, walked in turn: the loop or line around them is broken out of where
      # the game leaves, so each needs no guard.
      def expression_lines(lines, wanted)
        lines[0...-1].each { |line| statement(line) }
        wanted ? value(lines.last) : statement(lines.last)
      end

      # Runs the block, the walk of +line+. One that can leave from inside an expression, with more of the
      # line to run after, is put in a loop of one round, which leaving breaks out of: the rest of the
      # line does not run. In a loop the game runs, leaving breaks out of that.
      def leaving_line(line)
        return yield if @exit.nil? || @loops.any? { |frame| frame.played == true } || !leaves_in_expression?(line)

        answer = nil
        @builder.repeat(1) do
          @builder.note_leaving_block
          @leaving_lines += 1
          answer = yield
        ensure
          @leaving_lines -= 1
        end
        answer
      end

      # A loop of the game's inside an expression, at +node+, walked by the block: where it may have left
      # the method or block, what is around it is broken out of too.
      def leaving_loop(node)
        taken = @exit&.taken
        answer = yield
        break_on_exit_flag if @exit && @exit.taken != taken && @places_in_expressions.key?(node) && in_loop_to_leave?
        # No path goes on to the rest of the line from a loop that ends only by leaving.
        raise Stopped if answer.equal?(Loops::ENDS_BY_LEAVING) && @places_in_expressions.key?(node)

        answer
      end

      # +lines+, the rest of +node+, walked where the game has not left: in a branch on the flag, its
      # locals made variables first, a local made in it unset after. Gives what the last line gives where
      # +wanted+, kept where the game has not left.
      def guarded_lines(node, lines, wanted)
        promote_written!(lines.first, *lines)
        scope = @scopes.last
        before = scope.keys
        unset = unset_locals
        kept = nil
        @builder.note_game_test((!@exit.flag.read).open_branch)
        made = recorded_side(scope, before) do
          given = walk_lines(Lines.of(lines, node), wanted)
          next unless wanted
          next keep_exit_answer(lines.last, given) if method_body?(node)

          kept = Kinds::Variable.made(@builder, :answer, given, place(lines.last)) unless given.equal?(Loops::ENDS_BY_LEAVING)
        end
        unset_again(unset)
        merge_made(scope, made, [])
        kept ? kept.read : Loops::ENDS_BY_LEAVING
      end

      # The last lines, +body+, of +from+, a StatementsNode, walked as it is.
      Lines = Data.define(:body, :from) do
        def self.of(lines, node) = new(body: lines, from: node.is_a?(Lines) ? node.from : node)
      end

      # Is +node+ the lines of the method this walk is of, or the last of them?
      def method_body?(node) = @exit.kind == :method && (node.is_a?(Lines) ? node.from : node).equal?(body_lines(@found.node))

      # The last line of +node+ may have left: what it gives, or where it is the method's, kept as the
      # method's answer where the game did not leave, so nothing is left to keep.
      def guarded_answer(node, line, given)
        return given unless method_body?(node)

        @builder.note_game_test((!@exit.flag.read).open_branch)
        begin
          keep_exit_answer(line, given)
        ensure
          @builder.close_branch
        end
        Loops::ENDS_BY_LEAVING
      end

      # --- where a line leaves from ---

      # The places inside expressions under +node+: lines in parentheses, and loops, with more of a line to
      # run after them. None where nothing under it leaves.
      def expression_places(node, found = {}.compare_by_identity, inside: false)
        return found if node.nil?

        found[node] = true if inside && (node.is_a?(Prism::StatementsNode) || loop_node?(node))
        each_place(node, inside) { |child, child_inside, _in_loop, test| expression_places(child, found, inside: child_inside || test) }
        found
      end

      # Can +node+, a line, leave the method or block from inside an expression: by `return`, or by a
      # `next` of the block's own?
      #
      # The answer is worked out once for a node in a build, and for each way the question can be
      # asked of it. It reads the node, `inside`, `in_loop` and whether a `next` leaves
      # (#next_leaves?), nothing else, so those are the key. A walk asks again for every line it
      # reads, and a method body is read at every call of the method.
      def leaves_in_expression?(node, inside: false, in_loop: false)
        leaves = next_leaves?
        asked = Source.remembered(:leaves_in_expression, node) { Array.new(LEAVES_ASKED) }
        at = (inside ? 1 : 0) + (in_loop ? 2 : 0) + (leaves ? 4 : 0)
        known = asked[at]
        return known unless known.nil?

        asked[at] = leaves_in_expression_now?(node, inside, in_loop, leaves)
      end

      # The ways #leaves_in_expression? is asked of a node: `inside`, `in_loop` and a `next` that
      # leaves, each true or false.
      LEAVES_ASKED = 8

      # Does a `next` leave? It does where the block gives its own answer, or the walk is of a
      # block.
      def next_leaves? = (@next_answers || @exit&.kind == :block) ? true : false

      def leaves_in_expression_now?(node, inside, in_loop, leaves)
        return true if inside && (node.is_a?(Prism::ReturnNode) || (node.is_a?(Prism::NextNode) && !in_loop && leaves))
        return false if node.is_a?(Prism::DefNode) || node.is_a?(Prism::LambdaNode)

        each_place(node, inside) do |child, child_inside, loops, _test|
          return true if leaves_in_expression?(child, inside: child_inside, in_loop: in_loop || loops)
        end
        false
      end

      def loop_node?(node)
        node.is_a?(Prism::WhileNode) || node.is_a?(Prism::UntilNode) || node.is_a?(Prism::ForNode) ||
          (node.is_a?(Prism::CallNode) && node.block.is_a?(Prism::BlockNode))
      end

      # Each node under +node+, which is inside an expression where +inside+, as the block's arguments: the
      # node, whether it is inside one, whether it is in a loop of its own, and whether it is a loop's test.
      # A side of a test, and the last of some lines, is where the test and the lines are; so is the body of
      # a loop, whose leaving breaks it.
      def each_place(node, inside)
        same, loops, tests = places_under(node)
        node.compact_child_nodes.each do |child|
          yield child, inside || !holds?(same, child), holds?(loops, child), holds?(tests, child)
        end
      end

      # Is +child+ among +places+, the very node? Every child of a node's lines is, so a node of
      # lines has no list; a short list is read through, and a long one, a `case` of many branches,
      # is a table.
      def holds?(places, child)
        return true if places.equal?(EVERY_CHILD)
        return places.key?(child) if places.is_a?(Hash)

        places.any? { |each_node| each_node.equal?(child) }
      end

      EVERY_CHILD = :every_child
      NO_PLACES = [].freeze
      LINES_PLACES = [EVERY_CHILD, NO_PLACES, NO_PLACES].freeze
      NO_NODE_PLACES = [NO_PLACES, NO_PLACES, NO_PLACES].freeze
      LONG_LIST = 4

      # The nodes under +node+ that are where it is, those in a loop it is, and its test where it is
      # a loop. Worked out once for a node in a build: the walk asks again at every line it reads.
      def places_under(node)
        return LINES_PLACES if node.is_a?(Prism::StatementsNode)

        Source.remembered(:places_under, node) { places_of_lists(places_under_node(node)) }
      end

      # The lists of #places_under_node, which are made for the call and may hold nil, each as the
      # list, or the one empty list, or a table for a long one.
      def places_of_lists(lists)
        lists.each(&:compact!)
        return NO_NODE_PLACES if lists.all?(&:empty?)

        lists.map { |nodes| nodes.empty? ? NO_PLACES : (nodes.size < LONG_LIST ? nodes : identity_table(nodes)) }
      end

      def identity_table(nodes) = {}.compare_by_identity.tap { |table| nodes.each { |each_node| table[each_node] = true } }.freeze

      def places_under_node(node)
        case node
        when Prism::IfNode then [[node.statements, node.subsequent], [], []]
        when Prism::UnlessNode then [[node.statements, node.else_clause], [], []]
        when Prism::CaseNode, Prism::CaseMatchNode then [[*node.conditions, node.else_clause], [], []]
        when Prism::WhenNode, Prism::InNode, Prism::ElseNode then [[node.statements], [], []]
        when Prism::ParenthesesNode then [[node.body], [], []]
        when Prism::AndNode, Prism::OrNode then [[node.right], [], []]
        when Prism::WhileNode, Prism::UntilNode then [[node.predicate, node.statements], [node.predicate, node.statements], [node.predicate]]
        when Prism::ForNode then [[node.statements], [node.statements], []]
        when Prism::CallNode then node.block.is_a?(Prism::BlockNode) ? [[node.block], [node.block], []] : [[], [], []]
        when Prism::BlockNode then [[node.body], [node.body], []]
        else [[], [], []]
        end
      end
    end
  end
end
