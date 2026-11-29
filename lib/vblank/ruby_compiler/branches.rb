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
    # the other path, which the compiler does not build yet: reading it after the branch is refused.
    module Branches
      # A local one side of a played branch made and the other did not: its variable, which a
      # write after the branch sets on every path again.
      Unset = Data.define(:variable)

      # A local unset (Unset) when a played side or loop began: the scope holding it, its name,
      # and its slot then. A write on the side sets it there, and it is unset again after.
      UnsetLocal = Data.define(:scope, :name, :slot)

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
        when DSL::Condition then given
        when DSL::Value then given.boolean? ? Kinds::Variable.new(@builder, given, :flag).read : true
        when Kinds::State then true
        else given
        end
      end

      # `if` or `unless` at +node+ on +predicate+: +met+ runs where the test holds, +other+ where it
      # does not. +wanted+ when the branch's value is used.
      def branch(node, predicate, met, other, wanted:)
        test = truth(value(predicate))
        return side(test ? met : other, wanted) unless test.is_a?(DSL::Condition)

        played_branch(node, test, [met, other], wanted: wanted) { |yes| side(yes ? met : other, wanted) }
      end

      # A side of a branch: statements, an `else`, or an `elsif`.
      def side(node, wanted)
        return nil if node.nil?

        wanted ? value(node) : statement(node)
      end

      # A branch the game takes as it plays, on +test+: the block is called with true for the side
      # where the test holds and false for the other, each recorded on its side. +written+ are the
      # nodes whose writes of locals the branch holds.
      def played_branch(node, test, written, wanted:)
        promote_written!(node, *written)
        scope = @scopes.last
        before = scope.keys
        unset = unset_locals
        answer = nil
        if_node = test.open_branch
        made_met = recorded_side(scope, before) do
          given = yield(true)
          answer = keep_answer(node, answer, given) if wanted
        end
        set_met = unset_again(unset)
        test.open_other_branch(if_node)
        made_other = recorded_side(scope, before, unset: made_met) do
          given = yield(false)
          answer = keep_answer(node, answer, given) if wanted
        end
        set_other = unset_again(unset)
        merge_made(scope, made_met, made_other)
        set_on_both(set_met, set_other)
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
        unset.each { |name| scope[name] = Walk::Slot.new(value: Unset.new(scope[name].value), depth: @played_depth) }
        @played_depth += 1
        begin
          yield
        rescue Stopped
          # The side ends at its stop.
        ensure
          @played_depth -= 1
          @builder.close_branch
        end
        (scope.keys - before).reject { |name| unset.include?(name) && scope[name].value.is_a?(Unset) }
      end

      # After both sides: a local both made is a variable from here; one side made is unset.
      def merge_made(scope, made_met, made_other)
        (made_met | made_other).each do |name|
          held = scope[name].value
          variable = held.is_a?(Unset) ? held.variable : held
          set = made_met.include?(name) && made_other.include?(name)
          scope[name] = Walk::Slot.new(value: set ? variable : Unset.new(variable), depth: @played_depth)
        end
      end

      # The variable the branch's answer goes into, given +given+ on one side.
      def keep_answer(node, answer, given)
        refuse_not_built!(node, "A test whose answer is nil on one side, and that the game keeps,") if given.nil?
        return answer.write(given, place(node)) if answer

        Kinds::Variable.made(@builder, :answer, given, place(node))
      end

      # Every local of the pass that +nodes+ write and that holds a known value now becomes a
      # variable holding that value, written here, before the branch or loop that may change it.
      def promote_written!(node, *nodes)
        nodes.compact.flat_map { |each_node| local_writes(each_node) }.uniq.each do |depth, name|
          next unless pass_local?(depth)

          scope = pass_scope(depth)
          slot = scope[name]
          next if slot.nil? || slot.value.is_a?(Kinds::Variable) || slot.value.is_a?(Unset)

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
        refuse_not_built!(node, "`case ... in`") unless node.is_a?(Prism::CaseNode)
        subject = node.predicate ? taken(value(node.predicate)) : NO_SUBJECT
        case_clauses(node, node.conditions, subject, node.else_clause, wanted)
      end

      def case_clauses(node, clauses, subject, otherwise, wanted)
        return side(otherwise, wanted) if clauses.empty?

        clause, *rest = clauses
        test = clause.conditions.map { |condition| when_test(condition, subject) }.reduce { |one, other| either_test(one, other) }
        unless test.is_a?(DSL::Condition)
          return test ? side(clause.statements, wanted) : case_clauses(node, rest, subject, otherwise, wanted)
        end

        played_branch(node, test, [clause.statements, *rest, otherwise], wanted: wanted) do |yes|
          yes ? side(clause.statements, wanted) : case_clauses(node, rest, subject, otherwise, wanted)
        end
      end

      # Does a `when`'s +condition+ match +subject+, as Ruby's `condition === subject` answers?
      def when_test(condition, subject)
        given = value(condition)
        return truth(given) if subject.equal?(NO_SUBJECT)

        subject = settled(subject, condition)
        return made_when_test(condition, subject, given) if holds_made?(subject) || holds_made?(given)
        return truth(apply(condition, given, :===, [subject], {})) if object_with_own_test?(given)
        return given === subject unless played?(subject) || played?(given) # rubocop:disable Style/CaseEquality -- Ruby's own test of a `when`

        case given
        when Range then range_test(condition, subject, given.begin, given.end, given.exclude_end?)
        when Walk::PlayedRange
          given = settled_range(given, condition)
          range_test(condition, subject, given.low, given.high, given.exclusive)
        when Module then class_test(condition, subject, given)
        else truth(apply(condition, subject, :==, [given], {}))
        end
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
        when Module then class_test(node, subject, given)
        when Symbol, nil, true, false then false
        when Range, Walk::PlayedRange then refuse_not_built!(node, "A Range in a `when` on an object made as the game plays")
        else truth(apply(node, given, :===, [subject], {}))
        end
      end

      def range_test(node, subject, low, high, exclusive)
        if subject.is_a?(Kinds::State)
          # A Range of numbers holds no Symbol; one of names compares their spelling.
          return false if [low, high].all? { |each_end| each_end.nil? || each_end.is_a?(Numeric) || played?(each_end) }

          refuse_not_built!(node, "A Range of names tested on a Symbol the game works out")
        end

        above = low.nil? || apply(node, subject, :>=, [low], {})
        below = high.nil? || apply(node, subject, exclusive ? :< : :<=, [high], {})
        both_tests(above, below)
      end

      # A played value's kind is known, so a class in a `when` is decided while building.
      def class_test(node, subject, kind)
        return kind === :state if subject.is_a?(Kinds::State) # rubocop:disable Style/CaseEquality -- Ruby's own test of a `when`
        return (subject.kind <= kind) || false if subject.is_a?(Kinds::Made)

        refuse_not_built!(node, "`when #{kind}` on a test") unless subject.is_a?(DSL::Value)
        made = subject.fraction? ? 0.5 : 1
        kind === made # rubocop:disable Style/CaseEquality -- Ruby's own test of a `when`
      end

      # --- && and || ---

      def both_tests(one, other)
        return one ? other : one unless one.is_a?(DSL::Condition)
        return one & other if other.is_a?(DSL::Condition)

        other ? one : (@builder.consume_condition(one) && other)
      end

      def either_test(one, other)
        return one || other unless one.is_a?(DSL::Condition)
        return one | other if other.is_a?(DSL::Condition)

        other ? (@builder.consume_condition(one) && other) : one
      end

      # `a && b` at +node+. A played left side with a right side that does something (changes a
      # place, calls a routine) would need a branch, which is not built yet.
      def both(node)
        left = truth(value(node.left))
        return left ? value(node.right) : left unless left.is_a?(DSL::Condition)

        both_tests(left, played_side(node))
      end

      # `a || b` at +node+. A left side Ruby takes as true is the answer as it is: a number or a
      # name the game works out, not the true its truth is.
      def either(node)
        given = value(node.left)
        left = truth(given)
        return (left ? given : value(node.right)) unless left.is_a?(DSL::Condition)

        either_test(left, played_side(node))
      end

      # The right side of a join on a played test, worked out only where it does nothing but
      # answer, since the game asks both sides.
      def played_side(node)
        mark = @builder.statement_mark
        right = truth(value(node.right))
        refuse_not_built!(node, "`#{node.operator}` whose right side changes something") if @builder.recorded_since?(mark)
        refuse_not_built!(node, "`#{node.operator}` with a #{right.class} on its right") unless right.is_a?(DSL::Condition) || [true, false, nil].include?(right)

        right
      end
    end
  end
end
