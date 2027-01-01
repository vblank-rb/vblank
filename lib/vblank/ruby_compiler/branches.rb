# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The tests of per-frame code, mixed into Walk: `if`, `unless`, `case`, `&&`, `||` and the
    # locals a played test's sides write.
    #
    # A test is Ruby's truth: only nil and false are false, so a number, 0 too, is true, and a
    # test on a number the game works out is decided while building. A test on a played test
    # (DSL::Condition) is the game's branch, and both sides are recorded. The locals either side may
    # write are made variables first (#promote_written!), so the code after the branch reads
    # whichever side the game took. A local a side makes that the other does not is Ruby's nil on
    # the other path (NilCalls#unset_local).
    #
    # Method: partial evaluation (Jones, Gomard and Sestoft): a test on a known value is decided
    # while building, and one on a played value builds both sides.
    module Branches
      # A local one side of a played branch made and the other did not: its variable, which a
      # write after the branch sets on every path again.
      Unset = Data.define(:variable)

      # A local unset (Unset) when a played side or loop began: the scope holding it, its name,
      # and its slot then. A write on the side sets it there, and it is unset again after.
      UnsetLocal = Data.define(:scope, :name, :slot)

      # The two tests `receiver&.name` is as an `if`'s test, handled as `receiver && receiver.name`
      # is (#safe_call_tests): +present+ asks whether the receiver is there, +call+ asks the call on
      # it. The receiver is worked out once, by +present+, and kept in +shared+ for +call+.
      SafeCallPresent = Data.define(:node, :shared) do
        def compact_child_nodes = []
      end
      # +compared+ is the `== 12` the safe call is compared with, where the test is `receiver&.name == 12`: where
      # the receiver is nil that is false, so it is one more test on the call's answer.
      SafeCallRest = Data.define(:node, :shared, :compared) do
        def compact_child_nodes = [node.arguments, node.block, compared].compact
      end

      # The receiver of a safe call, kept between its two tests.
      SafeCallShared = Struct.new(:receiver)

      # The subject of a `case` written with none, whose each `when` is a test of its own.
      NO_SUBJECT = Object.new.freeze

      # The kinds of Prism node that write a local.
      LOCAL_WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
                      Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                      Prism::LocalVariableTargetNode].freeze

      private

      # Ruby's truth of +given+, or the played test it is.
      def truth(given)
        case given
        when Kinds::OrNil then or_nil_truth(given)
        when Kinds::Mixed then given.truth
        when Kinds::Words then words_truth(given)
        when Walk::PlayedLetter then or_nil?(given.code) ? truth(given.code) : true # a letter made nil by a `when nil`
        when DSL::Condition then given
        when DSL::Value
          return Kinds::Variable.new(@builder, given, :flag).read if given.boolean?

          # A number is true whatever it is, so nothing works it out.
          @number_taken_as_true = true
          note_nil_asked(given)
          unused_until_asked(given)
          return undecided_test if @builder.nil_unknown_yet?(given)

          true
        when Kinds::Made then record_truth(given)
        when Kinds::State
          # True whatever it holds, as a number is.
          unused_until_asked(given.handle)
          true
        else (nil_until_made = unmade_place(given)) ? or_nil_truth(nil_until_made) : given
        end
      end

      # An object is true, unless it is one a read past the end of an Array gave, which the next
      # build knows may be nil.
      def record_truth(given)
        note_nil_asked(given)
        @builder.nil_unknown_yet?(given) ? undecided_test : given
      end

      # The test +node+ is, where nothing reads more of it than whether it holds: `a || b` may have a
      # number on its right, which is true, where its value would be that number (NilOperators#joined_value).
      def test_of(node)
        case node
        when Prism::ParenthesesNode
          return test_of(node.body.body.first) if node.body.is_a?(Prism::StatementsNode) && node.body.body.one?
        when Prism::AndNode, Prism::OrNode then return joined_in_test(node)
        when SafeCallPresent then return safe_call_present_test(node)
        when SafeCallRest then return safe_call_rest_test(node)
        when Prism::CallNode
          return not_of(node, test: true) if node.name == :! && node.receiver && node.arguments.nil? && !node.safe_navigation?
          return safe_call(node, test: true) if node.safe_navigation? && node.block.nil? && !node.receiver.is_a?(Prism::SelfNode) && !Walk::REFLECTION.include?(node.name)
        end
        negated = @negated
        @negated = nil
        note_only_tested(node)
        given = value(node)
        @negated = negated
        # One object's own `!` is asked of it (Walk#not_of), where it is not nil for sure.
        refuse_own_not!(node, given) if negated == :chain || (negated && or_nil?(given))
        truth(given)
      end

      # `!` asks an object that has its own, which the truth of a chain (`!(a || b)`) does not.
      def refuse_own_not!(node, given)
        return refuse_own_nil_methods!(node, given) if or_nil?(given)
        if choice?(given) && given.members.any? { |each| game_source?(each.object ? method_of(each.object, :!) : each.kind.instance_method(:!)) }
          refuse_not_built!(node, "`!` of a chain that gives an object with its own `!`")
        end
        return unless made?(given) || Kinds::MadeVariable.keepable?(given)

        refuse_not_built!(node, "`!` of a chain that gives an object with its own `!`") if game_source?(method_of(given, :!))
      end

      # `if` or `unless` at +node+ on +predicate+: +met+ runs where the test holds, +other+ where it
      # does not. +wanted+ when the branch's value is used.
      def branch(node, predicate, met, other, wanted:)
        tests = joined_tests(predicate).flat_map { |each| safe_call_tests(each) || [each] }
        return branch_on_all(node, tests, met, other, wanted: wanted) if tests.drop(1).any? { |test| acts?(test) }

        test = test_of_branch(predicate, tests)
        return branch_on_all(node, tests, met, other, wanted: wanted) if test.equal?(NilOperators::NOT_JOINED)
        return side(test ? met : other, wanted) if @builder.shortcuts.proved?(:branches_not_taken) { !test.is_a?(DSL::Condition) }

        # With the shortcut off a test on a known value is a test the game makes, on the number Ruby's truth gives it.
        test = DSL::Condition.new(@builder, IR::Build.int(test ? 1 : 0)) unless test.is_a?(DSL::Condition)
        played_branch(node, test, [met, other], wanted: wanted, of_game: true) { |yes| side(yes ? met : other, wanted) }
      end

      # The test of an `if`'s +predicate+, or NOT_JOINED where it joins +tests+ by `&&` and a test after the first
      # records statements (a check of a place in an Array): those are taken back, since the branch is cheaper as a branch
      # inside a branch than as an answer kept in a variable and tested again.
      def test_of_branch(predicate, tests)
        return test_of(predicate) if tests.one?

        mark = @builder.undo_mark
        outside = @in_test_of_branch
        @in_test_of_branch = true
        begin
          return test_of(predicate)
        rescue JoinedByBranch => e
          raise unless e.walk.equal?(self)
        ensure
          @in_test_of_branch = outside
        end
        @builder.undo_to(mark)
        NilOperators::NOT_JOINED
      end

      # Raised out of an `if`'s test (#test_of_branch) in +walk+ where a test it joins turns out to
      # be a branch of its own: what the rest of the test would record is taken back whatever it is.
      # An Exception outside StandardError, as NilOperators::WantsBranch is.
      class JoinedByBranch < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :walk

        def initialize(walk)
          @walk = walk
          super("a test joined by a branch")
        end
      end

      # A test is about to be made a branch that keeps its answer. Leaves the `if`'s test it is
      # part of, if it is part of one.
      def leave_test_of_branch = @in_test_of_branch && raise(JoinedByBranch, self)

      # `receiver&.name` of a receiver the line only reads (a local or a field) as the two tests it
      # is, or nil where +node+ is no such call. A branch whose second test reads a list item is a
      # branch inside a branch, as `receiver && receiver.name` is, and not an answer kept in a
      # variable of the game's and tested again.
      def safe_call_tests(node)
        compared = node if node.is_a?(Prism::CallNode) && node.name == :== && node.arguments&.arguments&.one? &&
                           node.arguments.arguments.first.is_a?(Prism::IntegerNode)
        call = compared ? node.receiver : node
        return unless call.is_a?(Prism::CallNode) && call.safe_navigation? && call.block.nil?
        return if call.receiver.is_a?(Prism::SelfNode) || Walk::REFLECTION.include?(call.name)
        return unless call.receiver.is_a?(Prism::InstanceVariableReadNode) || call.receiver.is_a?(Prism::LocalVariableReadNode)

        shared = SafeCallShared.new
        [SafeCallPresent.new(node: call, shared:), SafeCallRest.new(node: call, shared:, compared:)]
      end

      # Whether the receiver of +part+'s safe call is there: false where it is nil, and true where
      # it never is.
      def safe_call_present_test(part)
        receiver = value(part.node.receiver)
        part.shared.receiver = receiver
        return present_test(receiver) if receiver.nil? || may_be_absent?(receiver)

        note_nil_asked(receiver)
        true
      end

      # The call of +part+'s safe call on its receiver, as a test, where the receiver is there.
      def safe_call_rest_test(part)
        node = part.node
        receiver = part.shared.receiver
        return false if nil_for_sure?(receiver)

        given = call_on(node, taken(may_be_nil?(receiver) ? taken_held(receiver) : receiver))
        refuse_own_not!(node, given) if @negated && or_nil?(receiver)
        given = apply(part.compared, given, :==, [value(part.compared.arguments.arguments.first)], {}) if part.compared
        truth(given)
      end

      # The tests +node+ joins by `&&`, in order: itself alone where it joins none.
      def joined_tests(node)
        case node
        when Prism::AndNode then [*joined_tests(node.left), *joined_tests(node.right)]
        when Prism::ParenthesesNode
          lines = node.body.is_a?(Prism::StatementsNode) ? node.body.body : []
          lines.one? && lines.first.is_a?(Prism::AndNode) ? joined_tests(lines.first) : [node]
        else [node]
        end
      end

      # A branch on all of +tests+ holding, one or more of which after the first write a local or jump:
      # a branch inside a branch, so +met+ reads what they wrote, and +other+, where there is one, on a
      # flag that +met+ sets.
      def branch_on_all(node, tests, met, other, wanted:)
        first, *rest = tests
        test = test_of(first)
        unless test.is_a?(DSL::Condition)
          return side(other, wanted) unless test

          return rest.empty? ? side(met, wanted) : branch_on_all(node, rest, met, other, wanted: wanted)
        end

        taken = other || wanted ? Kinds::Variable.made(@builder, :taken, false, place(node)) : nil
        answer = nil
        set_met = set_other = nil
        branch_where_all(node, test, rest, met) do
          taken&.write(true, place(node))
          given = side(met, wanted)
          answer = keep_answer(node, answer, given) if wanted
          set_met = set_locals
        end
        return nil unless taken

        other_goes_on = false

        played_branch(node, !taken.read, [other], wanted: false, of_game: true) do |holds|
          next unless holds

          given = side(other, wanted)
          answer = keep_answer(node, answer, given) if wanted
          set_other = set_locals
          other_goes_on = true
        end
        # Neither side goes on to the line after: each left or stopped.
        raise Stopped unless set_met || other_goes_on

        set_where_both(set_met, set_other)
        wanted ? answer&.read : nil
      end

      # Runs the block where +test+ and every one of +rest+ hold, each worked out where those before it
      # held.
      def branch_where_all(node, test, rest, met, &block)
        unless test.is_a?(DSL::Condition)
          return unless test

          return rest.empty? ? yield : branch_where_all(node, test_of(rest.first), rest.drop(1), met, &block)
        end

        played_branch(node, test, [*rest, met], wanted: false, of_game: true) do |holds|
          next unless holds

          rest.empty? ? yield : branch_where_all(node, test_of(rest.first), rest.drop(1), met, &block)
        end
      end

      # Each local of the pass set now, as [scope, name].
      def set_locals = @scopes.flat_map { |scope| scope.filter_map { |name, slot| [scope, name] unless slot.value.is_a?(Unset) } }

      # The locals that both sides of a branch set (+set_met+ and +set_other+, #set_locals at the end of
      # each, or nil for a side that ended by leaving), set from here where they are unset.
      def set_where_both(set_met, set_other)
        both = set_met && set_other ? set_met.select { |scope, name| set_other.any? { |each_scope, each_name| each_scope.equal?(scope) && each_name == name } } : (set_met || set_other || [])
        both.each do |scope, name|
          held = scope[name].value
          scope[name] = Walk::Slot.new(value: held.variable, depth: @played_depth) if held.is_a?(Unset)
        end
      end

      # A side of a branch: statements, an `else`, or an `elsif`.
      def side(node, wanted)
        return nil if node.nil?

        wanted ? value(node) : statement(node)
      end

      # A branch the game takes as it plays, on +test+: the block is called with true for the side
      # where the test holds and false for the other, each recorded on its side. +written+ are the
      # nodes whose writes of locals the branch holds. The variable its answer is kept in, where it is
      # +wanted+, is named +answer_name+. +of_game+ where the test is one the game wrote, and not
      # one the compiler makes for itself (PerFrameVerbs#under_game_test?).
      def played_branch(node, test, written, wanted:, answer_name: :answer, of_game: false)
        promote_written!(node, *written)
        scope = @scopes.last
        before = scope.keys
        unset = unset_locals
        answer = nil
        asked = known_where(test)
        noted = @builder.present_notes(self).size
        present_met = present_other = [].freeze
        if_node = test.open_branch
        @builder.note_game_test(if_node) if of_game
        met_goes_on = other_goes_on = false
        made_met = recorded_side(scope, before) do
          note_on_side(asked.held)
          given = yield(true)
          answer = keep_answer(node, answer, given, answer_name) if wanted
          met_goes_on = true
          present_met = present_since(noted)
        end
        set_met = unset_again(unset)
        test.open_other_branch(if_node)
        made_other = recorded_side(scope, before, unset: made_met) do
          note_on_side(asked.failed)
          given = yield(false)
          answer = keep_answer(node, answer, given, answer_name) if wanted
          other_goes_on = true
          present_other = met_goes_on ? present_met.select { |given_value| known_here?(given_value) } : present_since(noted)
        end
        set_other = unset_again(unset)
        going_on = [(if_node if met_goes_on), (if_node.else if other_goes_on)].compact
        @builder.choices.loop_rounds.note_branch(going_on, @builder.recording_container)
        # A side with nothing in it is no side: an `if` with an empty `else` jumps over it for nothing.
        if_node.else = nil if if_node.else&.children&.empty?
        # Neither side goes on to the line after: each left or stopped.
        raise Stopped unless met_goes_on || other_goes_on

        # A side that does not go on leaves no local unset in the lines after, which only the other reaches.
        made = made_met | made_other
        merge_made(scope, met_goes_on ? made_met : made, other_goes_on ? made_other : made)
        set_on_both(met_goes_on ? set_met : set_other, other_goes_on ? set_other : set_met)
        # What is not nil where each side that goes on to the lines after ends is not nil there.
        (other_goes_on ? present_other : present_met).each { |given_value| note_present(given_value) unless known_here?(given_value) }
        wanted ? answer&.read : nil
      end

      # Every local of the pass that is unset now (UnsetLocal), in any scope.
      def unset_locals
        @scopes.flat_map do |scope|
          scope.filter_map { |name, slot| UnsetLocal.new(scope, name, slot) if slot.value.is_a?(Unset) }
        end
      end

      # The locals of +unset+ that a played side or loop just walked set, each unset again: a
      # path that does not take the side leaves it as it was, nil to Ruby. A write sets the
      # local's own variable (Kinds::Variable#write gives itself), so the slot as it was holds
      # the variable the side wrote.
      def unset_again(unset)
        set = unset.reject { |local| local.scope[local.name].value.is_a?(Unset) }
        set.each { |local| local.scope[local.name] = local.slot }
      end

      # The locals unset before a played branch that both its sides set (+set_met+ and
      # +set_other+, each from #unset_again): set from here, on every path.
      def set_on_both(set_met, set_other)
        set_met.each do |local|
          next unless set_other.any? { |other| other.equal?(local) }

          local.scope[local.name] = Walk::Slot.new(value: local.slot.value.variable, depth: local.slot.depth)
        end
      end

      # Runs one side of a played branch, open since the caller opened it, and closes it. Gives the
      # locals the side made, by name. +unset+ are the other side's, which this side reads as nil.
      def recorded_side(scope, before, unset: [])
        unset.each { |name| scope[name] = Walk::Slot.new(value: unset_variable(scope[name].value), depth: @played_depth) }
        @played_depth += 1
        forget_known_fields!
        begin
          begin
            yield
          rescue Stopped
            # The side ends at its stop.
          end
          make_known_on_side_variables!
        ensure
          @played_depth -= 1
          forget_known_fields!
          @builder.close_branch
        end
        (scope.keys - before).reject { |name| unset.include?(name) && scope[name].value.is_a?(Unset) }
      end

      # After both sides: a local both made is a variable from here; one side made is unset.
      def merge_made(scope, made_met, made_other)
        (made_met | made_other).each do |name|
          held = unset_variable(scope[name].value)
          set = made_met.include?(name) && made_other.include?(name)
          scope[name] = Walk::Slot.new(value: set ? held.variable : held, depth: @played_depth)
        end
      end

      # A local holding +held+, unset: as it is where it is unset already.
      def unset_variable(held) = held.is_a?(Unset) ? held : Unset.new(held)

      # The variable the branch's answer goes into, given +given+ on one side.
      def keep_answer(node, answer, given, name = :answer)
        return answer if given.equal?(Loops::ENDS_BY_LEAVING)

        refuse_mixed_spot!(node, given)
        refuse_object_beside_self_call!(node, @answers_self_call_of && object_answer?(given))
        return write_handle_answer(answer, given, node) if answer

        Kinds::Variable.made(@builder, name, given, place(node)).tap { |made| write_nil_until_made(made, given, node) }
      end

      # Writes +given+ to +answer+, the variable of a test's or a method's answer, which another
      # side or way out wrote before.
      def write_handle_answer(answer, given, node)
        note_handle_given_on_side(answer, given, node)
        write_handle_or_nil(answer, given, node)
      end

      # Every local of the pass that +nodes+ write and that holds a known value now becomes a
      # variable holding that value, written here, before the branch or loop that may change it.
      def promote_written!(node, *nodes)
        nodes.compact.flat_map { |each_node| local_writes(each_node) }.uniq.each do |depth, name|
          next unless pass_local?(depth)

          scope = pass_scope(depth)
          slot = scope[name]
          next if slot.nil? || slot.value.is_a?(Kinds::Variable) || slot.value.is_a?(Unset) || library_handle_slot?(slot) || var_line_slot?(slot)
          refuse_not_built!(node, "`#{name}`, which holds a proc, set again under a test or a loop the game works out,") if slot.value.is_a?(OwnBlocks::OwnBlock)

          made = Kinds::Variable.made(@builder, name, slot.value, place(node))
          scope[name] = Walk::Slot.new(value: made, depth: slot.depth)
        end
      end

      # The locals +node+ writes, each as [depth from the scope being walked, name]. A block inside
      # counts its own scope, so a write it makes of a local outside it is a scope further out.
      def local_writes(node, offset = 0, found = [])
        if LOCAL_WRITES.any? { |kind| node.is_a?(kind) } && node.depth >= offset
          found << [node.depth - offset, node.name]
        end
        inner = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? offset + 1 : offset
        node.compact_child_nodes.each { |child| local_writes(child, inner, found) }
        found
      end

      # --- case ---

      # `case` at +node+: its subject worked out once, as it is then (Order), then each `when` in turn.
      def case_of(node, wanted:)
        subject = node.predicate ? taken(value(node.predicate)) : NO_SUBJECT
        note_nil_clause(node, subject)
        return nil if !wanted && dispatch_scenes_picked(node, subject)

        refuse_scene_case!(node, subject, wanted) if calls_scene?(node)
        case_clauses(node, node.conditions, subject, node.else_clause, wanted)
      end

      # A `when nil`, or `when NilClass`, handles a read that gives nil wherever it stands among the
      # clauses: a `when Integer` before it is answered while the game builds, so the walk would
      # else never come to it.
      def note_nil_clause(node, subject)
        return unless node.conditions.any? { |clause| clause.conditions.any? { |each| names_nil?(each) } }

        note_nil_asked(subject.is_a?(Order::Taken) ? subject.value : subject)
      end

      # Records the `case` at +node+ as the one dispatch that runs scenes, where it picks them by
      # +subject+, a number: each `when` whole numbers, or constants of them, and one `call` of a
      # scene. Gives whether it did.
      def dispatch_scenes_picked(node, subject)
        return false unless node.else_clause&.statements.nil? && node.conditions.all? { |clause| scene_clause?(clause) }
        return dispatch_fixed_scenes_picked(node, subject) if subject.is_a?(Integer) || subject.is_a?(Symbol)
        return false unless subject.is_a?(Order::Taken)

        # The subject itself, never a copy of it: nothing is recorded between where it was read and this dispatch, so
        # no copy is ever needed for the answer, and the scene's pictures are shown by the game's own variable
        # as the pass leaves it. A copy made at the start of the pass would show the scene the pass began in.
        picked = subject.value
        arms = node.conditions.map { |clause| [clause.conditions.map { |each| scene_number(each, picked) }, called_name(clause)] }
        record_scenes_picked(node, picked.is_a?(Kinds::State) ? picked.handle : picked, arms)
      end

      # The same, where what picks is fixed while the game builds (`state = 0`, and no line that
      # changes it): Ruby runs the scene the `when` names, so the dispatch is recorded too, over a
      # variable (FixedPicks). A value the line writes out (`case 0`) stays the chain of tests, as
      # does a `case` none of whose `when` holds the value: it runs nothing (#note_case_miss).
      def dispatch_fixed_scenes_picked(node, subject)
        return false if [Prism::IntegerNode, Prism::SymbolNode].any? { |kind| node.predicate.is_a?(kind) }

        picked = node.conditions.map { |clause| [clause.conditions.map { |each| value(each) }, called_name(clause)] }
        values = picked.flat_map(&:first)
        return false unless values.all? { |each| each.instance_of?(subject.class) }
        return false unless picked.all? { |_, name| @builder.scene_named?(name) }

        return note_case_miss(node, subject, values) unless values.include?(subject)

        pick = fixed_pick(node.predicate, scene_case_number(node, subject))
        # Noted as a place the game keeps: this build is refused at its end, and the next one reads
        # a variable there.
        return false if pick.keep&.call

        arms = picked.map { |given, name| [given.map { |each| scene_case_number(node, each) }, name] }
        record_scenes_picked(node, pick, arms)
      end

      # Tells the builder that no `when` of the `case` at +node+ holds +subject+, with the words
      # that refuse it where the value is written out (Builder::Scenes#refuse_missed_case!).
      # Answers false: the `case` is no dispatch.
      def note_case_miss(node, subject, values)
        if set_from_literals?(node.predicate)
          message = "#{place(node)}: `case #{node.predicate.slice}` is given #{subject.inspect}, and no `when` has " \
                    "#{subject.inspect}. Its `when` values are #{values.uniq.map(&:inspect).join(', ')}. To fix this, " \
                    "give one of those values."
        end
        @builder.note_missed_case(message)
        false
      end

      # The number that picks a scene for +given+, a whole number or a Symbol.
      def scene_case_number(node, given) = given.is_a?(Symbol) ? @builder.state_number(given, place(node)) : given

      def record_scenes_picked(node, subject, arms)
        return false unless @builder.record_scene_dispatch(subject, arms)

        arms.each { |_, name| @builder.note_routine_call(@routine, [name], place(node)) }
        forget_known_fields!
        true
      end

      # The number that `when` +node+ is of a scene dispatch on +picked+: what it is written as, or a Symbol's where
      # a Symbol picks. Anything else, nil, is none.
      def scene_number(node, picked)
        given = value(node)
        return given unless picked.is_a?(Kinds::State) || given.is_a?(Symbol)

        @builder.state_number(given, place(node)) if given.is_a?(Symbol) && picked.is_a?(Kinds::State)
      end

      def scene_clause?(clause) = clause.conditions.all? { |each| number_written?(each) } && !called_name(clause).nil?

      def number_written?(node)
        [Prism::IntegerNode, Prism::SymbolNode, Prism::ConstantReadNode, Prism::ConstantPathNode].any? { |kind| node.is_a?(kind) }
      end

      # Is a line of a side of the `case` at +node+ a `call` of a scene?
      def calls_scene?(node)
        sides = [*node.conditions, node.else_clause].filter_map { |side| side&.statements }
        sides.flat_map(&:body).any? { |line| (name = routine_called(line)) && @builder.scene_named?(name) }
      end

      # Refuses the `case` at +node+, which calls a scene and is no dispatch that runs scenes, saying why. What
      # it picks by may be a place this build does not know is played, so that is refused once all is recorded.
      def refuse_scene_case!(node, subject, wanted)
        fault = scene_case_fault(node, subject, wanted)
        raise Refused, scene_case_message(node, fault) if fault

        given = subject.is_a?(Order::Taken) ? subject.value : subject
        # A fixed number or name is nothing wrong in itself: where no `when` holds it, nothing runs.
        return if given.is_a?(Integer) || given.is_a?(Symbol)

        @builder.note_scene_case_fault(scene_case_message(node, scene_subject_fault(given)))
      end

      def scene_case_message(node, fault)
        "#{place(node)}: This `case` cannot run a scene, because #{fault}. A `case` that runs scenes picks by one whole number or Symbol. " \
          "Each `when` is whole numbers or Symbols, and each side is one `call` of a scene. To fix this, write the `case` that way, and " \
          "put any other code before or after it."
      end

      # What in the way the `case` at +node+ is written keeps it from running scenes, in words that follow
      # "because", or nil.
      def scene_case_fault(node, subject, wanted)
        return "its value is used" if wanted
        return "it has no number to pick by" if subject.equal?(NO_SUBJECT)
        return "it has an `else`" if node.else_clause&.statements

        node.conditions.lazy.filter_map { |clause| scene_clause_fault(clause) || scene_kind_fault(clause, subject) }.first
      end

      # Why a `when` of +clause+ is never what +subject+ holds, the one a Symbol and the other a whole number, or nil.
      def scene_kind_fault(clause, subject)
        kind = Kinds.of(subject.is_a?(Order::Taken) ? subject.value : subject)
        other = { number: Symbol, state: Integer }[kind] or return nil
        each = clause.conditions.find { |condition| value(condition).is_a?(other) } or return nil

        "`when #{each.slice}` is not #{kind == :state ? 'a Symbol, and it picks by one' : 'a whole number, and it picks by one'}"
      end

      def scene_clause_fault(clause)
        written = clause.conditions.map(&:slice).join(", ")
        other = clause.conditions.find { |each| !number_written?(each) || ![Integer, Symbol].any? { |kind| value(each).is_a?(kind) } }
        return "`when #{written}` is not whole numbers or Symbols" if other

        name = called_name(clause)
        return "the `when #{written}` side is not one `call` and nothing else" unless name

        "`call :#{name}` on the `when #{written}` side calls no scene" unless @builder.scene_named?(name)
      end

      # Why +given+, what a `case` picks by, picks no scene.
      def scene_subject_fault(given)
        kind = Kinds.of(given)
        return "the number it picks by can be nil" if or_nil?(given)
        return "it picks by #{Kinds::Variable::KIND_WORDS.fetch(kind) { Kinds::Variable.class_words(given) }}" unless %i[number state].include?(kind)

        "the number it picks by is worked out, and not one that the game keeps"
      end

      # The name the one line of +clause+ calls, `call :name`, or nil.
      def called_name(clause)
        lines = clause.statements&.body || []
        lines.one? ? routine_called(lines.first) : nil
      end

      # The name +line+ calls, where it is `call :name`, or nil.
      def routine_called(line)
        return nil unless line.is_a?(Prism::CallNode) && line.name == :call && line.receiver.nil? && line.block.nil?

        given = line.arguments&.arguments || []
        given.one? && given.first.is_a?(Prism::SymbolNode) ? given.first.unescaped.to_sym : nil
      end

      def case_clauses(node, clauses, subject, otherwise, wanted)
        return side(otherwise, wanted) if clauses.empty?

        clause, *rest = clauses
        test = clause.conditions.reduce(false) do |so_far, condition|
          joined_test(clause, so_far, condition, either: true) { when_test(condition, subject) }
        end
        unless test.is_a?(DSL::Condition)
          return test ? side(clause.statements, wanted) : case_clauses(node, rest, subject, otherwise, wanted)
        end

        played_branch(node, test, [clause.statements, *rest, otherwise], wanted: wanted, of_game: true) do |yes|
          yes ? side(clause.statements, wanted) : case_clauses(node, rest, subject, otherwise, wanted)
        end
      end

      # Does a `when`'s +condition+ match +subject+, as Ruby's `condition === subject` answers?
      def when_test(condition, subject)
        return test_of(condition) if subject.equal?(NO_SUBJECT)
        return spread_when_test(condition, subject) if condition.is_a?(Prism::SplatNode)

        given = value(condition)
        subject = settled(subject, condition)
        # What the `when`s before found it is not.
        subject = narrowed_choice(subject) if choice_of(subject)
        subject = taken(subject) if made?(subject)
        note_when(subject, given)
        refuse_not_built!(condition, "A lambda in a `when`") if [Proc, Method].any? { |kind| given.is_a?(kind) }
        when_matches(condition, subject, given)
      end

      # `when *items`: the subject matches where it matches any of the items of an Array the game
      # builds while it builds, as Ruby tries each in turn.
      def spread_when_test(condition, subject)
        spread = value(condition.expression)
        refuse_not_built!(condition, "`#{condition.slice}`") unless spread.instance_of?(Array)

        subject = settled(subject, condition)
        spread.reduce(false) { |so_far, item| either_test(so_far, when_matches(condition, subject, item)) }
      end

      # Does +given+, a `when`'s at +condition+, match +subject+?
      def when_matches(condition, subject, given)
        return letter_test(condition, subject, given) if subject.is_a?(Walk::PlayedLetter)
        return letter_test(condition, given, subject) if given.is_a?(Walk::PlayedLetter)

        return nil_test(subject) if (given.nil? || given.equal?(NilClass)) && unmade_place(subject)
        return or_nil_when_test(condition, subject, given) if or_nil?(subject) || or_nil?(given)

        given_matches(condition, subject, given)
      end

      # +subject+ is held against +given+, a `when`'s: nil tells itself from a number, as a test of it does.
      def note_when(subject, given)
        note_nil_asked(subject) if given.nil? && subject.is_a?(DSL::Value)
      end

      # Ruby's `given === subject`, +given+ being a `when`'s at +condition+.
      def given_matches(condition, subject, given)
        return words_when_test(condition, subject, given) if words?(subject) || words?(given)
        return truth(compare_of_sprites(subject, :==, given)) if sprites_compared?(subject, :==, [given], {})
        return class_question(condition, given, subject) if class_question?(given, :===, [subject])
        answer = choice_when_test(condition, subject, given)
        return answer unless answer.equal?(ArrayCalls::NOT_ANSWERED)
        return truth(apply(condition, given, :===, [subject], {})) if given.is_a?(Module)
        return array_when_test(condition, subject, given) if subject.is_a?(ArrayRoom) || given.is_a?(ArrayRoom)
        refuse_changed_contents!(condition, subject, given)
        return made_when_test(condition, subject, given) if holds_made?(subject) || holds_made?(given)
        return truth(apply(condition, given, :===, [subject], {})) if object_with_own_test?(given)
        return part_when_test(condition, subject, given) if Kinds::MadeVariable.keepable?(subject)
        return given === subject unless played?(subject) || played?(given) || given.is_a?(Walk::PlayedRange) # rubocop:disable Style/CaseEquality -- Ruby's own test of a `when`

        return mixed_range_test(condition, subject, given) if mixed?(subject) && (given.is_a?(Range) || given.is_a?(Walk::PlayedRange))

        case given
        when Range then range_test(condition, subject, given.begin, given.end, given.exclude_end?)
        when Walk::PlayedRange
          given = settled_range(given, condition)
          range_test(condition, subject, given.low, given.high, given.exclusive)
        else truth(apply(condition, subject, :==, [given], {}))
        end
      end

      # `when given` on +part+, one setup made, +given+ being no object of the game's: a number asks the part's own `==`,
      # and nothing else of Ruby's is equal to it.
      def part_when_test(condition, part, given)
        return truth(apply(condition, part, :==, [given], {})) if given.is_a?(Numeric) || (given.is_a?(DSL::Value) && !given.boolean?)
        return false unless given.is_a?(Range) || given.is_a?(Walk::PlayedRange)

        refuse_not_built!(condition, "A Range in a `when` on #{Kinds::Variable.class_words(part)}") if method_of(part, :coerce)
        false
      end

      # Refuses `when given` on +subject+, collections Ruby holds, where Ruby's own test would read what
      # setup left in one: an Array the game changes, or an object, whose fields it may change and whose
      # `==` may be the game's.
      def refuse_changed_contents!(node, subject, given)
        return unless [Array, Hash, Set].any? { |kind| given.is_a?(kind) }
        return if played?(subject) || [Numeric, Symbol, String, Range, nil, true, false].any? { |kind| kind === subject } # rubocop:disable Style/CaseEquality -- any of them
        return unless given.is_a?(Set) || [Array, Hash, Set].any? { |kind| subject.is_a?(kind) }
        return if given.is_a?(Set) && given.none? { |item| item.is_a?(Struct) || item.is_a?(Data) } && plain_contents?(given) && no_item_of?(subject)
        return if same_items?(subject, given) || (plain_contents?(subject) && plain_contents?(given))

        refuse_not_built!(node, "A `when` on an Array, a Hash or a Set that holds an Array or an object of the game's")
      end

      # Is +subject+ an object that is in no collection of plain values, as Ruby's own `eql?` has it?
      def no_item_of?(subject) = Kinds::MadeVariable.keepable?(subject) && compared_by_members?(subject)

      # Do two Arrays hold the same objects, item for item?
      def same_items?(one, other)
        [one, other].all?(Array) && one.size == other.size && one.each_index.all? { |at| one[at].equal?(other[at]) }
      end

      # Is +value+ one the game cannot change: a number, a name, a String, nil, true, false, a Range, a
      # frozen Struct or Data that Ruby compares by its members, or a collection the game does not change,
      # of such alone?
      def plain_contents?(value, seen = {}.compare_by_identity)
        case value
        when Numeric, Symbol, String, nil, true, false, Range then true
        when Array, Hash, Set
          return false if seen.key?(value) || holds_array_room?(value)

          seen[value] = true
          value.to_a.all? { |item| plain_contents?(item, seen) }
        when Struct, Data
          return false if seen.key?(value) || !value.frozen? || !compared_by_members?(value)

          seen[value] = true
          Kinds::MadeVariable.fields_of(value).each_value.all? { |held| plain_contents?(held, seen) }
        else false
        end
      end

      # Does Ruby compare +value+ with another object by its own `==`, `eql?` and `hash`?
      def compared_by_members?(value)
        %i[== eql? hash].all? { |name| Making::RUBY_EQUALITY_OWNERS.include?(method_of(value, name)&.owner) }
      end

      # `when given` with an Array the game changes on either side: no other value but an Array is equal
      # to one.
      def array_when_test(node, subject, given)
        refuse_not_built!(node, "A `when` on an Array that the game changes") if given.is_a?(Array) || subject.is_a?(Array) || given.equal?(subject)
        truth(apply(node, given, :==, [subject], {}))
      end

      # Is +given+, in a `when`, an object setup made, whose `===` is Ruby's or the game's own?
      def object_with_own_test?(given)
        return false unless Kinds::MadeVariable.keepable?(given)

        method = method_of(given, :===)
        !method.nil? && (method.owner.equal?(Kernel) || game_source?(method))
      end

      # `when given` with a made object on either side (Making): Ruby asks +given+'s own `===`,
      # whichever object that is. A class is decided by the made object's class; a Symbol, nil,
      # true and false match only themselves; anything else is asked as a call.
      def made_when_test(node, subject, given)
        case given
        when Symbol, nil, true, false then false
        when Range, Walk::PlayedRange then refuse_not_built!(node, "A Range in a `when` on an object made as the game plays")
        else truth(apply(node, given, :===, [subject], {}))
        end
      end

      # Is +name+ on +receiver+ a Range of numbers asked whether it holds a number the game works out? (A number known
      # while building is Ruby's own answer.)
      def range_includes?(receiver, name, arguments, keywords)
        %i[include? member? cover? ===].include?(name) && keywords.empty? && arguments.one? &&
          (receiver.instance_of?(Range) || receiver.is_a?(Walk::PlayedRange)) && number_asked?(receiver, arguments.first)
      end

      # Is +given+ a number the game works out, or any number asked of a Range whose ends the game works out?
      def number_asked?(range, given)
        return true if range.is_a?(Walk::PlayedRange) && given.is_a?(Numeric)

        played?(given) && Kinds.of(given) == :number
      end

      # `range.include?(number)`: Ruby's own answer for a Range of numbers, which is the test `when range` makes: the number
      # is not below the first and is below (or at) the last.
      def range_includes(node, range, number)
        if range.is_a?(Walk::PlayedRange)
          range = settled_range(range, node)
          return range_test(node, number, range.low, range.high, range.exclusive)
        end

        range_test(node, number, range.begin, range.end, range.exclude_end?)
      end

      def range_test(node, subject, low, high, exclusive)
        if subject.is_a?(Kinds::State)
          # A Range of numbers holds no Symbol; one of names compares their spelling.
          return false if [low, high].all? { |each_end| each_end.nil? || each_end.is_a?(Numeric) || played?(each_end) }

          refuse_not_built!(node, "A Range of names tested on a Symbol the game works out")
        end

        # A Range of names or Strings holds no number.
        return false if [low, high].any? { |each_end| Arithmetic::NO_NUMBERS.any? { |kind| each_end.is_a?(kind) } }

        above = low.nil? || apply(node, subject, :>=, [low], {})
        below = high.nil? || apply(node, subject, exclusive ? :< : :<=, [high], {})
        both_tests(above, below)
      end

      # Is `name` on +receiver+ given +arguments+ a class asked, by Ruby's own `===`, whether a value is one
      # of it?
      def class_question?(receiver, name, arguments)
        name == :=== && receiver.is_a?(Module) && arguments.size == 1 && core_method?(receiver, :===, Module)
      end

      # `kind === value`: the kind of every value is known while building.
      def class_question(node, kind, value)
        made_of =
          case value
          when Walk::PlayedLetter then return letter_test(node, value, kind)
          when Kinds::OrNil then return or_nil_class_question(node, kind, value)
          when Kinds::Mixed then return value.class_test(kind)
          when Kinds::Words then return words_class_question(kind, value)
          when Kinds::Choice then return one_of_test(value, members_of(value, kind))
          when ArrayRoom, Walk::PlayedArray then Array
          when Walk::PlayedRange then Range
          when Kinds::State then Symbol
          when Kinds::Made
            note_class_asked(node, value, "`case` or `===`")
            value.kind
          when DSL::Condition then return test_class_question(kind, value)
          when DSL::Value
            return test_class_question(kind, value) if value.boolean?

            unused_until_asked(value)
            value.fraction? ? Float : Integer
          else return kind === value # rubocop:disable Style/CaseEquality -- Ruby's own test of a class
          end
        made_of <= kind || false
      end

      # `kind === given`, +given+ being true or false as the game plays: known for a class both are of, or
      # neither is, and otherwise what it holds, or the opposite.
      def test_class_question(kind, given)
        of_true, of_false = [TrueClass, FalseClass].map { |each_kind| each_kind <= kind || false }
        return of_true ? truth(given) : opposite(truth(given)) unless of_true == of_false

        unused_until_asked(given)
        of_true
      end

      # --- && and || ---

      def both_tests(one, other)
        return one ? other : one unless one.is_a?(DSL::Condition)
        return all_of(one, other) if other.is_a?(DSL::Condition)

        other ? one : (@builder.consume_condition(one) && other)
      end

      # +joined+, the `and` or `or` of +one+ and +other+ the compiler just made, marked as one whose
      # list reads lie inside their lists (Nodes::Binop): the callers refuse a right side that reads
      # an item not known to be inside (#reads_list_item_not_known_inside?) before they join. Left
      # alone where +joined+ is one of its sides or no join, which were made elsewhere.
      def joined_with_reads_inside(joined, one, other)
        node = joined.node if joined.is_a?(DSL::Condition)
        return joined unless node && node.kind == :binop && %i[and or].include?(node.op)
        return joined if [one, other].any? { |side| side.is_a?(DSL::Condition) && side.node.equal?(node) }

        node.reads_inside = true
        joined
      end

      def either_test(one, other)
        return one || other unless one.is_a?(DSL::Condition)
        return any_of(one, other) if other.is_a?(DSL::Condition)

        other ? (@builder.consume_condition(one) && other) : one
      end

      # +left+ and the test the block gives, walked from +written+, joined by `&&`, or by `||` where
      # +either+. Ruby works the right side out only where the left has not decided. A right side that
      # does nothing but answer is asked on every pass, which nothing can tell. One that does something
      # is walked on its side of a branch the game takes, and the answer is kept: one that writes a local
      # or a field, or jumps (#acts?), and one found to record something (a check of a place in an Array,
      # a stop), which is taken back and walked again there.
      def joined_test(node, left, written, either:)
        return (left ? either || truth(yield) : either && truth(yield)) unless left.is_a?(DSL::Condition)

        unless acts?(written) || (made?(@self) && @self.building?)
          joined = asked_open(left, either: either) do
            right = yield
            next NilOperators::NOT_JOINED if reads_list_item_not_known_inside?(right)

            joined_with_reads_inside(either ? either_test(left, right) : both_tests(left, right), left, right)
          end
          return joined unless joined.equal?(NilOperators::NOT_JOINED)
        end
        joined_test_by_branch(node, left, written, either: either) { yield }
      end

      # The same as a branch the game takes. What the right side's test says of a value is known of the
      # answer too: where `a && b` is true `b` was asked, and nothing between has written what it read.
      def joined_test_by_branch(node, left, written, either:)
        leave_test_of_branch
        known = [].freeze
        # Its answer is no object's, which the place of an `if` that starts with this test may be.
        answer = truth(played_branch(node, left, [written], wanted: true, answer_name: :joined_test, of_game: true) do |holds|
          next either if holds == either

          yield.tap do |right|
            asked = known_where(right)
            known = (either ? asked.failed : asked.held).map(&:value)
          end
        end)
        left_known = known_by(left)
        after = known.map { |each| taken(each) }
        tested(answer, held: either ? [] : [*left_known.held, *after], failed: either ? [*left_known.failed, *after] : [])
      end

      # The kinds of Prism node that do something the walk keeps no statement of: a local or a field the
      # walk knows the value of written, and a jump out of the line.
      ACTS = [*LOCAL_WRITES, Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode,
              Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableTargetNode,
              Prism::BreakNode, Prism::NextNode, Prism::ReturnNode].freeze

      # Does +node+, or anything inside it, write or jump?
      def acts?(node) = ACTS.any? { |kind| node.is_a?(kind) } || node.compact_child_nodes.any? { |child| acts?(child) }

      # `a && b`, or `a || b` where +either+, at +node+, a line whose answer nothing uses: its right side
      # walked for what it does, where the left has not decided.
      def joined_statement(node, either:)
        left = test_of(node.left)
        unless left.is_a?(DSL::Condition)
          statement(node.right) unless (left ? true : false) == either
          return
        end

        played_branch(node, left, [node.right], wanted: false, of_game: true) { |holds| statement(node.right) unless holds == either }
      end
    end
  end
end
