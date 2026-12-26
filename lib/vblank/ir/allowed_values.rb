# frozen_string_literal: true

module VBlank
  module IR
    # What a test says of each variable it names: the values the variable can have where the test
    # holds. Two tests whose values of one variable do not meet never hold at one time
    # (ShownTogether).
    #
    # `a == 1 && b != 2` says `a` is 1 and `b` is anything but 2. `or` says only what both sides
    # say of one variable, `a == 1 || a == 2`; a variable one side alone names can then have any
    # value. A test this cannot read (an order, a sum, a random draw) says nothing, so the variables
    # it names can have any value.
    module AllowedValues
      # The values in +values+, or, +inverted+, every value but those.
      ValueSet = Data.define(:values, :inverted) do
        def self.only(value) = new(values: [value].freeze, inverted: false)
        def self.all_but(value) = new(values: [value].freeze, inverted: true)

        def allows?(value) = values.include?(value) != inverted

        # Is a value none of the sets name allowed?
        def allows_other? = inverted

        def complement = with(inverted: !inverted)

        def intersection(other)
          return ValueSet.new(values: (values | other.values).freeze, inverted: true) if inverted && other.inverted
          return other.intersection(self) if inverted

          ValueSet.new(values: values.select { |value| other.allows?(value) }.freeze, inverted: false)
        end

        def union(other) = complement.intersection(other.complement).complement
      end

      module_function

      # What +cond+ holding says (what +cond+ not holding says, +negated+), by variable name. The
      # block gives the test a local variable's name stands for, the one it was last set to, or nil.
      def of(cond, negated: false, &definition)
        case cond.kind
        when :var_ref then of_variable(cond.name, 0, equal: negated, &definition)
        when :binop then of_operation(cond, negated, &definition)
        else {}
        end
      end

      def of_operation(cond, negated, &definition)
        case cond.op
        when :and, :or
          sides = [cond.lhs, cond.rhs].map { |side| of(side, negated: negated, &definition) }
          (cond.op == :and) == negated ? either(*sides) : both(*sides)
        when :==, :!=
          of_comparison(cond, negated != (cond.op == :!=), &definition)
        else {}
        end
      end

      # +cond+ is `lhs == rhs`, or, +differs+, its opposite.
      def of_comparison(cond, differs, &definition)
        value, other = cond.rhs.kind == :int ? [cond.rhs, cond.lhs] : [cond.lhs, cond.rhs]
        return {} unless value.kind == :int
        return of_variable(other.name, value.value, equal: !differs, &definition) if other.kind == :var_ref
        # `test == 0` is "not test", and `test != 0` is the test, for a test that answers 0 or 1.
        return of(other, negated: !differs, &definition) if value.value.zero?

        {}
      end

      # The variable +name+ equal to +value+, or not, and where it is a local set to a test, what
      # that test says.
      def of_variable(name, value, equal:, &definition)
        own = { name => equal ? ValueSet.only(value) : ValueSet.all_but(value) }
        test = value.zero? && definition&.call(name)
        test ? both(own, of(test, negated: equal, &definition)) : own
      end

      # What two tests that both hold say.
      def both(first, second) = first.merge(second) { |_, one, other| one.intersection(other) }

      # What two tests say where one of them holds.
      def either(first, second)
        (first.keys & second.keys).to_h { |name| [name, first[name].union(second[name])] }
      end
    end
  end
end
