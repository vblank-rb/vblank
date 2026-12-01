# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A whole number and a fraction worked out together, which Ruby answers as a fraction (a Float).
    #
    # A console's fraction is a whole number of 65536ths in 32 bits (DSL::Fraction), so it holds
    # from -32768 to just under 32768. A known fraction is the nearest of those, and an answer made
    # of it and a whole number is exact from there. A whole number can be far past what a fraction
    # holds, so one the game works out is tested first where it may be, and the game stops in words
    # on the pass the answer does not fit. An answer of two fractions the game works out wraps past
    # that, as one of two whole numbers does past 32 bits.
    module Fractions
      BITS = DSL::Fraction::DEFAULT_BITS
      # One past the biggest whole number a fraction holds.
      WHOLES = 1 << (31 - BITS)

      REMAINDERS = %i[% modulo].freeze
      OPERATORS = [:+, :-, :*, :/, *REMAINDERS].freeze

      module_function

      # Is +name+ of +receiver+ and +arguments+ answered here: an operator of a whole number and a fraction, or
      # a remainder of a fraction the game works out?
      def mixed?(receiver, name, arguments)
        return false unless OPERATORS.include?(name) && arguments.one?
        return true if REMAINDERS.include?(name) && fraction?(receiver) && Kinds.played?(receiver) && (arguments.first.is_a?(Integer) || name == :modulo)

        Arithmetic.whole_with_fraction?(receiver, arguments)
      end

      # What +name+ of +left+ and +right+ answers (#mixed?). +place+ is where the line is, for the words a stop gives.
      def answer(builder, left, name, right, place)
        # A whole number divided by a fraction is divided as it is.
        refuse_unkept!(left, place) unless name == :/ && left.is_a?(Integer)
        refuse_unkept!(right, place)
        refuse_zero!(builder, right, place) if name == :/ || REMAINDERS.include?(name)
        case name
        when :+ then sum(builder, left, name, right, place) { |one, other| one + other }
        when :- then sum(builder, left, name, right, place) { |one, other| one - other }
        when :* then product(builder, left, right, place)
        when :/ then quotient(builder, left, right, place)
        else as_fraction(builder, left, name, place) % as_fraction(builder, right, name, place)
        end
      end

      # +number+, a whole number the game works out, as a fraction.
      def to_f(builder, number, place) = as_fraction(builder, number, :to_f, place)

      # The block's answer of +left+ and +right+. Where one is a known fraction, the number is held to what
      # the answer fits, and the sum is right even where the number alone wraps.
      def sum(builder, left, name, right, place)
        known = [left, right].find { |side| side.is_a?(Float) }
        return yield(as_fraction(builder, left, name, place), as_fraction(builder, right, name, place)) unless known

        stop_outside(builder, known.equal?(left) ? right : left, *ends_beside(left, name, right), name, place)
        yield(whole?(left) ? left.to_f : left, whole?(right) ? right.to_f : right)
      end

      # The least and the most whole numbers whose sum or difference with the known fraction among +left+ and
      # +right+ fits.
      def ends_beside(left, name, right)
        known = [left, right].find { |side| side.is_a?(Float) }
        count = name == :- && known.equal?(right) ? -scaled(known) : scaled(known)
        low = -((count - IR::Int32::MIN) >> BITS)
        high = (IR::Int32::MAX - count) >> BITS
        name == :- && known.equal?(left) ? [-((IR::Int32::MAX - count) >> BITS), (count - IR::Int32::MIN) >> BITS] : [low, high]
      end

      # A whole number times the 65536ths of a fraction is the answer's, where that fits in 32 bits.
      def product(builder, left, right, place)
        whole, fraction = whole?(left) ? [left, right] : [right, left]
        stop_outside(builder, whole, *ends_of_multiple(scaled(fraction)), :*, place) if fraction.is_a?(Float)
        fraction.is_a?(Float) ? whole * fraction : fraction * whole
      end

      # The least and the most whole numbers that fit in 32 bits multiplied by +count+.
      def ends_of_multiple(count)
        return [IR::Int32::MIN, IR::Int32::MAX] if count.zero?

        ends = [-(-IR::Int32::MIN / count.abs), IR::Int32::MAX / count.abs]
        count.negative? ? ends.map(&:-@).reverse : ends
      end

      def quotient(builder, left, right, place)
        return left / right unless whole?(left)

        stop_outside(builder, left, *ends_of_quotient(scaled(right)), :/, place) if right.is_a?(Float)
        left / (right.is_a?(Float) ? left.coerce(right).first : right)
      end

      # The least and the most whole numbers whose answer, divided by +count+ 65536ths, fits.
      def ends_of_quotient(count)
        ends = [((IR::Int32::MIN - 1) * count.abs) >> (2 * BITS), ((IR::Int32::MAX + 1) * count.abs) - 1 >> (2 * BITS)]
        ends = [ends.first + 1, ends.last]
        count.negative? ? ends.map(&:-@).reverse : ends
      end

      # +side+ as a fraction. A whole number the game works out is held to what one holds.
      def as_fraction(builder, side, name, place)
        return side if fraction?(side)
        return side.to_f if side.is_a?(Integer)

        stop_outside(builder, side, -WHOLES, WHOLES - 1, name, place)
        side.to_f
      end

      # The game stops where +number+, a whole number it works out, is outside +least+ and +most+, unless its
      # tree proves that it never is.
      def stop_outside(builder, number, least, most, name, place)
        below = builder.place_below(number)
        return if below && below - 1 <= most && !least.positive?

        outside = (number < least) | (number > most)
        outside.record_branch do
          builder.record_stop("#{place}: The answer of `#{name}` is a fraction that the console cannot keep. A fraction is from -32768 to 32767. " \
                              "To fix this, keep the number whole, or make it smaller before this line.", checked: true)
        end
      end

      # A known number past what a fraction holds, or that is no number.
      def refuse_unkept!(side, place)
        return unless side.is_a?(Float) || side.is_a?(Integer)
        return if side.is_a?(Float) && side.finite? && scaled(side).between?(IR::Int32::MIN, IR::Int32::MAX)
        return if side.is_a?(Integer) && side.between?(-WHOLES, WHOLES - 1)

        raise Refused.at(place, "A fraction of #{side.to_f}", why: "A fraction on the console is from -32768 to 32767.",
                                                              fix: "To fix this, use a smaller number, or whole numbers.")
      end

      # Ruby's answer is Infinity, or no number.
      def refuse_zero!(builder, divisor, place)
        if divisor.is_a?(Numeric)
          return unless divisor.zero?

          raise Refused.at(place, "Dividing by #{divisor}", why: "Ruby answers Infinity or NaN, and a fraction on the console holds neither.",
                                                            fix: "To fix this, divide by another number.")
        end

        (divisor == 0).record_branch do # rubocop:disable Style/NumericPredicate -- the game's test
          builder.record_stop("#{place}: This line divides a fraction by 0. Ruby answers Infinity or NaN, and the console can keep neither. " \
                              "To fix this, test the number for 0 before this line.", checked: true)
        end
      end

      # How many 65536ths +fraction+, a known one, is.
      def scaled(fraction) = DSL::Fraction.scale(fraction, BITS)

      def fraction?(side) = side.is_a?(Float) || (side.is_a?(DSL::Value) && side.fraction?)
      def whole?(side) = !fraction?(side)
    end
  end
end
