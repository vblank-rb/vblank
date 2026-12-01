# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A whole number and a fraction worked out together, which Ruby answers as a fraction (a Float).
    #
    # A console's fraction is a whole number of 65536ths in 32 bits (DSL::Fraction), so it holds
    # from -32768 to just under 32768. A known fraction is the nearest of those, and an answer made
    # of it and a whole number is exact from there. A whole number can be far past what a fraction
    # holds, so one the game works out is tested first where it may be, and the game stops in words
    # on the pass the answer does not fit. A remainder, and a sum with a fraction the game works out, work on
    # the whole number as a fraction, so there the number itself must fit. A known number past it is refused where a line works with it,
    # and compared as it is: the answer is the same whatever the fraction is. An answer past it of two
    # fractions wraps, as one of two whole numbers does past 32 bits, and a quotient is held at the end.
    module Fractions
      BITS = DSL::Fraction::DEFAULT_BITS
      # One past the biggest whole number a fraction holds.
      WHOLE_NUMBERS_END = 1 << (31 - BITS)

      # The least and the most a fraction holds.
      LEAST = IR::Int32::MIN.fdiv(1 << BITS)
      MOST = IR::Int32::MAX.fdiv(1 << BITS)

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

      # The answer of +name+ on +fraction+, one the game works out, given a known number past what a fraction
      # holds, or NONE where it is given none. One worked with is refused.
      def past_answer(builder, fraction, name, arguments, place)
        return order_of_past(fraction, arguments.first) if name == :<=> && past?(fraction) && arguments.one?
        return Arithmetic::NONE unless Kinds.played?(fraction) && fraction?(fraction) && arguments.any? { |given| past?(given) }

        case name
        when *COMPARED then compared_with_past(name, arguments.first)
        when :<=> then order_beside_past(arguments.first)
        when :between? then between_past?(fraction, *arguments, place)
        when :* then past_multiple(builder, fraction, arguments.first, place)
        # A whole number divides the 65536ths.
        when :/ then arguments.first.is_a?(Integer) ? Arithmetic::NONE : refuse_unkept!(arguments.first, place)
        when :+, :-, *REMAINDERS then refuse_unkept!(arguments.first, place)
        else Arithmetic::NONE
        end
      end

      COMPARED = %i[< <= > >= == != === eql? equal?].freeze

      # Is +number+ a known number past what a fraction holds, or no number?
      def past?(number)
        case number
        when Float then !number.finite? || !scaled(number).between?(IR::Int32::MIN, IR::Int32::MAX)
        when Integer then !number.between?(-WHOLE_NUMBERS_END, WHOLE_NUMBERS_END - 1)
        else false
        end
      end

      def compared_with_past(name, number)
        return name == :!= if number.is_a?(Float) && number.nan?

        Arithmetic.beyond_every_number(name, number.positive?)
      end

      # +number+, a known one past what a fraction holds, `<=>` +fraction+, or NONE where that is none.
      def order_of_past(number, fraction)
        return Arithmetic::NONE unless Kinds.played?(fraction) && fraction?(fraction)

        order_beside_past(number)&.-@
      end

      def order_beside_past(number)
        return nil if number.is_a?(Float) && number.nan?

        number.positive? ? -1 : 1
      end

      # Is +fraction+ from +low+ to +high+, one or both past what it holds?
      def between_past?(fraction, low, high, place)
        [low, high].each { |each_end| refuse_no_number!(each_end, place) }
        return false unless [[low, :>=], [high, :<=]].all? { |each_end, test| !past?(each_end) || compared_with_past(test, each_end) }
        return true if past?(low) && past?(high)

        past?(low) ? fraction <= high : fraction >= low
      end

      def past_multiple(builder, fraction, number, place)
        refuse_unkept!(number, place) if number.is_a?(Float)
        stop_outside(builder, DSL::Value.new(builder, fraction.node), *ends_of_multiple(number), :*, place)
        fraction * number
      end

      # The ends +low+ and +high+ of a clamp of a fraction, each nil where there is none: a missing or a farther
      # one is the farthest a fraction reaches. An answer past that is refused.
      def clamp_ends(low, high, place)
        [low, high].each { |each_end| refuse_no_number!(each_end, place) }
        refuse_unkept!(low, place) if past?(low) && low.positive?
        refuse_unkept!(high, place) if past?(high) && high.negative?
        [low.nil? || past?(low) ? LEAST : low, high.nil? || past?(high) ? MOST : high]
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

      # A known fraction kept in a place, where +place+ is the line.
      def refuse_unkept_place!(value, place)
        refuse_unkept!(value, place) if value.is_a?(Float)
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

        stop_outside(builder, side, -WHOLE_NUMBERS_END, WHOLE_NUMBERS_END - 1, name, place)
        side.to_f
      end

      # The game stops where +number+, a whole number it works out, is outside +least+ and +most+, unless its
      # tree proves that it never is.
      def stop_outside(builder, number, least, most, name, place)
        below = builder.place_below(number)
        return if below && below - 1 <= most && !least.positive?

        outside = (number < least) | (number > most)
        outside.record_branch do
          builder.record_stop("#{place}: `#{name}` makes a fraction that the console cannot keep. A fraction is from -32768 to 32767. " \
                              "To fix this, keep the number whole, or make it smaller before this line.", checked: true)
        end
      end

      # A known number past what a fraction holds, or that is no number.
      def refuse_unkept!(side, place)
        return unless past?(side)

        raise Refused.at(place, "A fraction of #{side.to_f}", why: "A fraction on the console is from -32768 to 32767.",
                                                              fix: "To fix this, use a smaller number, or whole numbers.")
      end

      # Ruby raises for an end that is no number.
      def refuse_no_number!(number, place)
        refuse_unkept!(number, place) if number.is_a?(Float) && number.nan?
      end

      # Ruby's answer is Infinity, or no number.
      def refuse_zero!(builder, divisor, place)
        if divisor.is_a?(Numeric)
          return unless divisor.zero? || (divisor.is_a?(Float) && scaled(divisor).zero?)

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
