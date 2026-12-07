# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A known number past what the number beside it can hold: a whole number past 32 bits beside one the
    # game works out, or any past 32768 beside a fraction it works out. Put on the console it would wrap.
    #
    # Compared, it needs no place there: the answer is the same whatever the game's number is. Worked
    # with, it is refused where Ruby's answer could fit and the wrapped one would differ.
    #
    # From 2**31 to 2**32 a whole number can also be meant as the bits of a negative one, which a place
    # given it holds. Whether the two are equal is then refused, and the number must be written as the
    # console keeps it.
    module PastNumbers
      COMPARED = %i[< <= > >= == != === eql? equal?].freeze
      EQUALITY = %i[== != === eql? equal?].freeze
      BIT_TESTS = %i[anybits? allbits? nobits?].freeze
      DIVIDING = %i[/ % div modulo remainder].freeze

      module_function

      # The answer of +name+ on +receiver+ given +arguments+, a known number past the played one beside it, or
      # Arithmetic::NONE where there is none.
      def answer(builder, receiver, name, arguments, place)
        if name == :<=> && arguments.one? && past?(receiver, arguments.first)
          order = order_beside(receiver)
          return order && -order
        end
        return Arithmetic::NONE unless arguments.any? { |given| past?(given, receiver) }

        case name
        when *COMPARED then compared(receiver, name, arguments.first, place)
        when :<=> then order_beside(arguments.first)
        when :between? then between?(receiver, *arguments, place)
        else Fractions.fraction?(receiver) ? Fractions.worked_with_past(builder, receiver, name, arguments.first, place) : divided_by_past(name, arguments.first, place)
        end
      end

      # Is +number+ a known one past what +beside+, a number the game works out, can hold?
      def past?(number, beside)
        return false unless beside.is_a?(DSL::Value) && !beside.boolean?
        return Fractions.past?(number) if beside.fraction?

        number.is_a?(Integer) && !number.between?(IR::Int32::MIN, IR::Int32::MAX)
      end

      # What `beside name number` answers.
      def compared(beside, name, number, place)
        return name == :!= if number.is_a?(Float) && number.nan?

        refuse_bits!(number, place) if EQUALITY.include?(name) && !beside.fraction?
        Arithmetic.beyond_every_number(name, number.positive?)
      end

      def order_beside(number)
        return nil if number.is_a?(Float) && number.nan?

        number.positive? ? -1 : 1
      end

      def between?(beside, low, high, place)
        [low, high].each { |each_end| Fractions.refuse_no_number!(each_end, place) }
        past_low, past_high = [low, high].map { |each_end| past?(each_end, beside) }
        return false if (past_low && low.positive?) || (past_high && high.negative?)
        return true if past_low && past_high

        past_low ? beside <= high : beside >= low
      end

      # The ends +low+ and +high+ of a clamp of +beside+, each nil where there is none: a missing or a farther one
      # is the farthest the number reaches. An answer past that is refused.
      def clamp_ends(beside, low, high, place)
        [low, high].each { |each_end| Fractions.refuse_no_number!(each_end, place) }
        least, most = beside.fraction? ? [Fractions::LEAST, Fractions::MOST] : [IR::Int32::MIN, IR::Int32::MAX]
        past_low, past_high = [low, high].map { |each_end| past?(each_end, beside) }
        refuse_kept!(beside, low, place) if past_low && low.positive?
        refuse_kept!(beside, high, place) if past_high && high.negative?
        [low.nil? || past_low ? least : low, high.nil? || past_high ? most : high]
      end

      # The bigger (+name+ :max) or smaller of +beside+ and +number+, which is past it.
      def extreme(beside, number, name)
        return beside unless number.positive? == (name == :max)

        beside.discard! unless beside.handle?
        number
      end

      def divided_by_past(name, number, place)
        refuse_whole!(number, place) if DIVIDING.include?(name) || (BIT_TESTS.include?(name) && number.bit_length > 32)

        Arithmetic::NONE
      end

      def refuse_kept!(beside, number, place)
        beside.fraction? ? Fractions.refuse_unkept!(number, place) : refuse_whole!(number, place)
      end

      def refuse_whole!(number, place)
        raise Refused.at(place, "A whole number of #{number}", why: "A whole number on the console is from -2147483648 to 2147483647.",
                                                               fix: "To fix this, use a smaller number.")
      end

      def refuse_bits!(number, place)
        return unless number.is_a?(Integer) && number.between?(IR::Int32::MAX + 1, (1 << 32) - 1)

        raise Refused.at(place, "A test of whether a number is #{number}",
                         why: "The console keeps that number as #{IR::Int32.wrap(number)}, so it cannot tell the two apart.",
                         fix: "To fix this, compare with #{IR::Int32.wrap(number)}.")
      end
    end
  end
end
