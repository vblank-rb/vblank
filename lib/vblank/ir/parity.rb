# frozen_string_literal: true

module VBlank
  module IR
    # Is this number always even, always odd, or can it be either?
    #
    # Most numbers a game works out are unknowable until it runs — but not all of
    # them. A game that lays its world out on a grid writes `cell * 8`, and however
    # the game works `cell` out, eight times anything is even. Proving that lets a
    # backend emit one shape of code where it would otherwise emit both and pick at
    # run time, and lets the cost model price the shape that will actually run
    # instead of the dearer of the two.
    #
    # This lives in the IR because it is a fact about the program, not about a
    # machine: the same proof holds whoever runs the tree. It survives a machine's
    # wrap-around too — a whole-number machine wraps at an even width, and adding,
    # subtracting or multiplying inside that width cannot change whether a number is
    # even.
    #
    # The one rule that matters: an answer of nil means "either, as far as this can
    # tell", and every kind and operator not named below falls through to it. Saying
    # "even" about a number that can be odd is the mistake with real consequences —
    # a backend would emit the wrong code and the estimate would be under what the
    # game costs — so the default is silence, and a new kind of expression is unknown
    # until somebody proves otherwise here.
    module Parity
      # @return [:even, :odd, nil] nil when it can be either
      #
      # A kept variable (Build::KEPT_VARIABLE_PREFIX) holds a number the game worked out and
      # stored: it is even where each value the program stores in it is, which +value+'s program
      # settles, or where it is named in +kept_even+ (names a builder proved even as it copied
      # them, before the program holds the copy).
      def self.of(value, seen = [], kept_even = nil)
        case value
        when Integer then value.even? ? :even : :odd
        when Node then of_node(value, seen, kept_even)
        end
      end

      # True when +value+ is provably even. The question most callers actually ask,
      # and it reads better than comparing to a symbol at the call site.
      def self.even?(value, kept_even: nil) = of(value, [], kept_even) == :even

      def self.of_node(node, seen, kept_even)
        case node.kind
        when :int then of(node.value)
        when :neg then of(node.operand, seen, kept_even) # away from zero or toward it, it is the same number of ones
        when :binop then of_binop(node, seen, kept_even)
        when :var_ref then of_kept_variable(node, seen, kept_even)
        end
      end

      # A kept variable is even where every value stored in it is, as far as the stores can be
      # followed: one that stores itself (a counter) is not shown even by itself.
      def self.of_kept_variable(node, seen, kept_even)
        name = node.name
        return :even if kept_even&.include?(name)
        return unless name.to_s.start_with?(Build::KEPT_VARIABLE_PREFIX) && !seen.include?(name)
        # Must stay unproved while the program is still being written: a store added later can
        # make it odd, and reading the stores walks the whole tree on every question.
        return unless node.written?

        values = node.root.kept_variable_sets[name.to_sym]
        :even if !values.empty? && values.all? { |value| of(value, [*seen, name], kept_even) == :even }
      end

      def self.of_binop(node, seen, kept_even)
        lhs = of(node.lhs, seen, kept_even)
        rhs = of(node.rhs, seen, kept_even)
        case node.op
        when :- then remainder_taken_off?(node) ? :even : sum_parity(lhs, rhs)
        when :+ then sum_parity(lhs, rhs)
        when :& then :even if lhs == :even || rhs == :even
        when :* then product_parity(lhs, rhs)
        # What is left over after taking whole multiples of an even number out of an
        # even number is even. Every other pairing can land either way.
        when :% then :even if lhs == :even && rhs == :even
        end
      end

      # Adding or subtracting: two of a kind make an even number, a mismatched pair
      # makes an odd one. Both sides have to be known — an unknown one moves the
      # answer as much as it likes.
      def self.sum_parity(lhs, rhs)
        return unless lhs && rhs

        lhs == rhs ? :even : :odd
      end

      # Multiplying is the useful one, and the only rule here that can answer while
      # half the expression stays a mystery: an even number times anything is even,
      # because the two is still in there whatever it is multiplied by. That is what
      # proves `cell * 8` even without knowing a thing about `cell`.
      def self.product_parity(lhs, rhs)
        return :even if lhs == :even || rhs == :even

        :odd if lhs == :odd && rhs == :odd
      end

      # Is +node+ `x - (x % 2)`, where x is a variable or a number? The remainder is the odd one
      # out of x, so taking it off leaves a whole number of pairs, for any x. Only a variable or a
      # number reads the same twice: a scanline, a timer or the clock can move between two reads.
      def self.remainder_taken_off?(node)
        rest = node.rhs
        stable_read?(node.lhs) && rest.is_a?(Node) && rest.kind == :binop &&
          rest.op == :% && known_integer(rest.rhs) == 2 && same_expression?(node.lhs, rest.lhs)
      end

      # Is +value+ a number or a variable, which two reads in one expression give the same answer?
      def self.stable_read?(value)
        value.is_a?(Integer) || (value.is_a?(Node) && %i[int var_ref].include?(value.kind))
      end

      # The Integer written for +value+ (a number or an `int` node), or nil.
      def self.known_integer(value)
        return value if value.is_a?(Integer)

        value.value if value.is_a?(Node) && value.kind == :int
      end

      # Are +one+ and +other+ the same Integer, or the same tree of the same kinds and operands?
      def self.same_expression?(one, other)
        return one == other unless one.is_a?(Node) && other.is_a?(Node)

        one.kind == other.kind && one.attrs.keys == other.attrs.keys &&
          one.attrs.all? { |name, value| same_expression?(value, other.attrs[name]) }
      end

      private_class_method :of_node, :of_binop, :sum_parity, :product_parity,
                           :remainder_taken_off?, :stable_read?, :same_expression?,
                           :known_integer,
                           :of_kept_variable
    end
  end
end
