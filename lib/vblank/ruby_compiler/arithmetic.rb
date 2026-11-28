# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a core method answers on a played number where Ruby's answer is not the handle's own
    # (DSL::Value): division, which Ruby rounds down where the handle rounds toward zero, and the
    # questions every object answers (`nil?`).
    #
    # ### Division
    #
    # Ruby's `/` on two whole numbers rounds down, on negative numbers too: -7 / 2 is -4. The
    # console's divide rounds toward zero and gives -3, so the compiler corrects it: the remainder
    # Ruby's `%` gives (which takes the divisor's sign, as the IR's does) is taken off first, so the
    # divide that follows is exact, and exact division rounds no way at all. By a power of two the
    # answer is a shift, which rounds down already, and costs one instruction. `remainder` is
    # Ruby's own truncating one. `VBlank.game ..., division: :toward_zero` rounds every `/` toward
    # zero instead, and makes `%` the truncating remainder (Settings#division). `div` and `modulo`
    # stay Ruby's floor division, as do the compiler's own sums, such as a loop's count.
    #
    # Ruby raises ZeroDivisionError for a whole number divided by 0. So does the game: a divisor it
    # works out is tested first, and the game stops with Ruby's words on the pass it is 0
    # (IR::Nodes::Stop). A fraction divided by 0 is Ruby's Infinity, which a fraction cannot hold;
    # that stays the handle's.
    module Arithmetic
      # The answer where this module has none, and the handle's own method answers.
      NONE = Object.new.freeze

      module_function

      # What +name+ on +receiver+ given +arguments+ answers, one or more of them played, or NONE.
      # +place+ is where the line is ("game.rb:42"), for the words a stop gives.
      def answer(builder, settings, receiver, name, arguments, place)
        if whole_with_fraction?(receiver, arguments)
          raise Refused.not_built_yet(place, "`#{name}` of a whole number the game works out and a fraction, which Ruby answers as a fraction,")
        end

        case name
        when :nil? then Kinds.played?(receiver) && arguments.empty? ? false : NONE
        when :/ then whole?(receiver, arguments) ? divide(builder, settings.division, receiver, arguments.first, place) : NONE
        when :div then whole?(receiver, arguments) ? divide(builder, :floor, receiver, arguments.first, place) : NONE
        when :%
          return NONE unless whole?(receiver, arguments)

          settings.division == :toward_zero ? remainder(builder, receiver, arguments.first, place) : modulo(builder, receiver, arguments.first, place)
        when :modulo then whole?(receiver, arguments) ? modulo(builder, receiver, arguments.first, place) : NONE
        when :remainder then whole?(receiver, arguments) ? remainder(builder, receiver, arguments.first, place) : NONE
        when :fdiv, :divmod then raise Refused.not_built_yet(place, "`#{name}` on a number the game works out")
        else NONE
        end
      end

      # Does +name+ round as the game set rather than as Ruby's own does on known numbers? Only `/`
      # and `%`: `div` and `modulo` are Ruby's floor division whatever the game set, as in Ruby.
      def rounds_toward_zero?(settings, name) = settings.division == :toward_zero && %i[/ %].include?(name)

      # Is a played whole number worked out with a fraction? Ruby's answer is a Float, which a
      # place of whole numbers cannot hold, and the handle's own operator refuses it.
      def whole_with_fraction?(receiver, arguments)
        return false unless arguments.size == 1

        sides = [receiver, arguments.first]
        sides.any? { |given| given.is_a?(DSL::Value) && !given.fraction? && !given.boolean? } &&
          sides.any? { |given| given.is_a?(Float) || (given.is_a?(DSL::Value) && given.fraction?) }
      end

      # Are +receiver+ and its one argument whole numbers?
      def whole?(receiver, arguments)
        arguments.size == 1 && [receiver, arguments.first].all? do |given|
          given.is_a?(Integer) || (given.is_a?(DSL::Value) && !given.fraction? && !given.boolean?)
        end
      end

      # +number+ / +divisor+, rounded as +division+ (Settings#division) says.
      def divide(builder, division, number, divisor, place)
        return known_toward_zero(builder, number, divisor, place) unless Kinds.played?(number) || Kinds.played?(divisor)

        number = handle(number, divisor)
        stop_on_zero(builder, divisor, place)
        return number / divisor if division == :toward_zero
        return number >> power_of_two(divisor) if power_of_two(divisor)

        (number - (number % divisor)) / divisor
      end

      def modulo(builder, number, divisor, place)
        number = handle(number, divisor)
        stop_on_zero(builder, divisor, place)
        number % divisor
      end

      # Two known whole numbers divided toward zero, worked out while building.
      def known_toward_zero(builder, number, divisor, place)
        builder.stop_here!("#{place}: divided by 0 (ZeroDivisionError)") if divisor.zero?

        quotient = number.abs / divisor.abs
        number.negative? == divisor.negative? ? quotient : -quotient
      end

      def remainder(builder, number, divisor, place)
        unless Kinds.played?(number) || Kinds.played?(divisor)
          return number.remainder(divisor) unless divisor.zero?

          builder.stop_here!("#{place}: divided by 0 (ZeroDivisionError)")
        end

        number = handle(number, divisor)
        stop_on_zero(builder, divisor, place)
        number - ((number / divisor) * divisor)
      end

      # The played side as the one asking: a known number divided by a played one is the played
      # one's known number divided, as Ruby's coerce has it.
      def handle(number, divisor) = number.is_a?(DSL::Value) ? number : divisor.coerce(number).first

      # How many places +divisor+, a known power of two from 2 up, shifts by, or nil.
      def power_of_two(divisor)
        return nil unless divisor.is_a?(Integer) && divisor > 1 && (divisor & (divisor - 1)).zero?

        divisor.bit_length - 1
      end

      # The stop Ruby's ZeroDivisionError is, where +divisor+ is 0 or may be.
      def stop_on_zero(builder, divisor, place)
        message = "#{place}: divided by 0 (ZeroDivisionError)"
        builder.stop_here!(message) if divisor.is_a?(Integer) && divisor.zero?
        return unless divisor.is_a?(DSL::Value)

        (divisor == 0).record_branch { builder.record_stop(message) } # rubocop:disable Style/NumericPredicate -- the game's test
      end
    end
  end
end
