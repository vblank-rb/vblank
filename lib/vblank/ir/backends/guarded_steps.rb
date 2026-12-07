# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a test says of a variable at the `add` or `sub` it guards, for NumberRanges.
      #
      # `s += 1 if s < 50` adds to `s` only while `s` is below 50, so the sum is at most 50 however
      # long it runs, and `if p < 0 then p += 64 elsif p >= 64 then p -= 64` brings `p` in from
      # either side. Neither is a bound a range gets from the sum alone, which grows by the step
      # every round. A +Constraint+ says the variable is at most (or at least) what the number it
      # was compared with can be, and holds only where the step is the first statement of the
      # branch to name the variable: a statement between could have moved it.
      #
      # The else of a test holds the opposite, and an else that is itself a test (an `elsif`)
      # holds both: the first test failed and the second passed.
      class GuardedSteps
        # +side+ is :upper (the variable is at most the highest +bound+ can be, plus +slack+) or
        # :lower (at least the lowest +bound+ can be, plus +slack+). +bound+ is a value node.
        Constraint = Data.define(:side, :bound, :slack)

        # A step brought back by the test that follows it: `g += 1` then `g = 0 if g > 100`. The
        # variable is the sum only between the two; once the test has run it is the number written
        # (+reset+, a value node) or what +constraints+ leave of the sum.
        ResetPair = Data.define(:constraints, :reset)

        # Each comparison as [side for the variable on its left, the slack that side takes from the
        # number compared with, the comparison written the other way round, the comparison when it
        # fails].
        COMPARISONS = {
          :< => [:upper, -1, :>, :>=],
          :<= => [:upper, 0, :>=, :>],
          :> => [:lower, 1, :<, :<=],
          :>= => [:lower, 0, :<=, :<]
        }.each_value(&:freeze).freeze

        # +untouched+, given a statement and a variable's name, says whether the statement leaves
        # the variable alone (NumberRanges#leaves_alone?).
        def initialize(program, &untouched)
          @untouched = untouched
          @constraints = {}.compare_by_identity
          @pairs = {}.compare_by_identity
          program.walk do |node|
            visit_test(node, {}) if node.kind == :if
            node.children.each_with_index { |step, at| note_reset_pair(node.children, at) if %i[add sub].include?(step.kind) }
          end
        end

        # What is known of the variable a +step+ (an `add` or `sub` node) changes, where it runs;
        # empty where nothing is.
        def constraints_of(step) = @constraints.fetch(step, [])

        # The ResetPair a +step+ (an `add` or `sub` node) is the first half of, or nil.
        def reset_pair_of(step) = @pairs[step]

        private

        # The statements after +statements+[+at+] up to the next test, none naming its variable: if
        # that test's first statement writes the variable and the rest leave it alone, the two are a
        # pair, and so is it only if the test's failing leaves a bound on the variable.
        def note_reset_pair(statements, at)
          step = statements[at]
          statements.drop(at + 1).each do |later|
            if later.kind == :if
              pair = reset_pair(later, step.var)
              @pairs[step] = pair if pair
              return
            end
            return unless unseen?(later, step.var)
          end
        end

        # Whether +statement+ neither writes nor reads variable +name+. A step a test brings back is
        # the sum for an instant, and what reads it then (anything between the two, or the number
        # the test writes) would work from a number its range at rest does not hold.
        def unseen?(statement, name)
          @untouched.call(statement, name) && statement.walk.none? { |inner| inner.kind == :var_ref && inner.name == name }
        end

        def reset_pair(test, name)
          first, *rest = test.children
          return unless first&.kind == :set && first.var == name
          return unless rest.all? { |statement| unseen?(statement, name) } && unseen?(first.value, name)
          return if test.else && !unseen?(test.else, name)

          # The test runs while the variable holds the sum, but the range of what it is compared
          # with is worked out at rest, so a limit that reads the variable is no limit.
          constraints = facts_when(test.cond, false).fetch(name, []).select { |constraint| unseen?(constraint.bound, name) }
          ResetPair.new(constraints: constraints, reset: first.value) unless constraints.empty?
        end

        def visit_test(test, known)
          visit_block(test.children, merged(known, facts_when(test.cond, true)))
          visit_block(test.else&.children || [], merged(known, facts_when(test.cond, false)))
        end

        # Each statement of a branch in order. A fact about a variable lasts until a statement
        # names that variable.
        def visit_block(statements, known)
          statements.each do |statement|
            @constraints[statement] = (constraints_of(statement) | known.fetch(statement.var, [])) if %i[add sub].include?(statement.kind)
            visit_test(statement, known) if statement.kind == :if
            known = known.reject { |name, _| !@untouched.call(statement, name) }
          end
        end

        def merged(known, found)
          known.merge(found) { |_name, before, now| before | now }
        end

        # The constraints on variables that +cond+ gives when it is +truth+.
        def facts_when(cond, truth)
          return {} unless cond.is_a?(Node) && cond.kind == :binop

          if cond.op == :and
            return truth ? merged(facts_when(cond.lhs, true), facts_when(cond.rhs, true)) : {}
          elsif cond.op == :or
            return truth ? {} : merged(facts_when(cond.lhs, false), facts_when(cond.rhs, false))
          end
          return {} unless COMPARISONS.key?(cond.op)

          compared(cond.op, cond.lhs, cond.rhs, truth).merge(compared(COMPARISONS.fetch(cond.op)[2], cond.rhs, cond.lhs, truth)) do |_name, a, b|
            a | b
          end
        end

        # The constraint on +variable+ (when it is a variable) from `variable op other` being
        # +truth+.
        def compared(op, variable, other, truth)
          return {} unless variable.is_a?(Node) && variable.kind == :var_ref

          op = COMPARISONS.fetch(op)[3] unless truth
          side, slack = COMPARISONS.fetch(op)
          { variable.name => [Constraint.new(side: side, bound: other, slack: slack)] }
        end
      end
    end
  end
end
