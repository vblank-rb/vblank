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
      # +place+ is where the line is ("game.rb:42"), for the words a stop gives. +in_library+ is
      # true where the line is in a file of the library walked as game code, whose stops the
      # game's author cannot change (#stop_on_ends_out_of_order).
      def answer(builder, settings, receiver, name, arguments, place, in_library: false)
        past = PastNumbers.answer(builder, receiver, name, arguments, place)
        return past unless past.equal?(NONE)

        if whole_with_fraction?(receiver, arguments)
          return fdiv(builder, receiver, arguments.first, place) if name == :fdiv
          return compared_with_fraction(builder, receiver, name, arguments.first, place) if COMPARISONS.key?(name)
          return Fractions.answer(builder, known_side(receiver), name, known_side(arguments.first), place) if Fractions.mixed?(receiver, name, arguments)

          raise Refused.not_built_yet(place, "`#{name}` of a whole number the game works out and a fraction, which Ruby answers as a fraction,")
        end

        return Fractions.answer(builder, receiver, name, arguments.first, place) if Fractions.mixed?(receiver, name, arguments)
        return Fractions.to_f(builder, receiver, place) if name == :to_f && arguments.empty? && number?(receiver) && !receiver.fraction?

        if number?(receiver)
          refuse_no_number!(builder, receiver, name, arguments.first, place) if arguments.one? && TAKE_NUMBER.include?(name)
          arguments.each { |each_end| refuse_no_number!(builder, receiver, :>=, each_end, place) } if name == :between?
        end

        case name
        when :nil? then Kinds.played?(receiver) && arguments.empty? ? false : NONE
        when :==, :!= then equality(receiver, name, arguments)
        # The handle's own rounds down, one instruction, and `floor` is that.
        when :to_i then arguments.empty? && Fractions.fraction?(receiver) ? receiver.truncate : NONE
        when :/ then whole?(receiver, arguments) ? divide(builder, settings.division, receiver, arguments.first, place) : NONE
        when :div then whole?(receiver, arguments) ? divide(builder, :floor, receiver, arguments.first, place) : NONE
        when :%
          return NONE unless whole?(receiver, arguments)

          settings.division == :toward_zero ? remainder(builder, receiver, arguments.first, place) : modulo(builder, receiver, arguments.first, place)
        when :modulo then whole?(receiver, arguments) ? modulo(builder, receiver, arguments.first, place) : NONE
        when :remainder then whole?(receiver, arguments) ? remainder(builder, receiver, arguments.first, place) : NONE
        when :nonzero? then arguments.empty? && number?(receiver) ? nonzero(builder, receiver) : NONE
        when :gcd then whole?(receiver, arguments) ? gcd(builder, receiver, arguments.first) : NONE
        when :lcm then whole?(receiver, arguments) ? lcm(builder, receiver, arguments.first) : NONE
        when :fdiv then whole?(receiver, arguments) ? fdiv(builder, receiver, arguments.first, place) : NONE
        when :bit_length then arguments.empty? && number?(receiver) && !receiver.fraction? ? bit_length(builder, receiver) : NONE
        when :size then arguments.empty? && number?(receiver) && !receiver.fraction? ? whole_number_size(receiver) : NONE
        when :integer? then arguments.empty? && number?(receiver) ? !receiver.fraction? : NONE
        when :ceildiv then whole?(receiver, arguments) ? ceildiv(builder, receiver, arguments.first, place) : NONE
        when :sqrt then receiver.equal?(Integer) && whole_argument?(arguments) ? integer_sqrt(builder, arguments.first, place) : NONE
        when :divmod then raise Refused.not_built_yet(place, "`#{name}` on a number the game works out")
        when :<=> then arguments.size == 1 ? order(builder, receiver, arguments.first) : NONE
        when :clamp then clamp_call(builder, receiver, arguments, place, in_library)
        when :[] then whole?(receiver, arguments) && !receiver.is_a?(Integer) && !receiver.is_a?(DSL::SaveDataPeek) ? bit_of(receiver, arguments.first) : NONE
        when :anybits?, :allbits?, :nobits?
          whole?(receiver, arguments) && receiver.is_a?(DSL::Value) ? bits_test(receiver, name, arguments.first) : NONE
        else NONE
        end
      end

      # +number+ moved one +step+ toward +target+ and never past it (DSL::Value#approach), all three
      # known as the game builds.
      def approach_known(number, target, step)
        raise ArgumentError, "approach's step must be positive. You gave #{step}." unless step.positive?

        return number + (target - number).clamp(-step, step) unless [number, target, step].all?(Integer)

        # The console works in signed 32 bits (DSL::Value#approach), so the fold wraps as it does.
        IR::Int32.add(number, IR::Int32.sub(target, number).clamp(-step, step))
      end

      # +side+, or the number it is where the line wrote it (DSL::Value#coerce).
      def known_side(side)
        return side unless side.is_a?(DSL::Value) && !side.fraction? && side.node.kind == :int

        side.discard!
        side.node.value
      end

      # The comparisons of a whole number and a fraction that are true or false, and each one with
      # its sides traded: `1.5 > n` is `n < 1.5`.
      COMPARISONS = { "<": :>, "<=": :>=, ">": :<, ">=": :<=, "==": :==, "!=": :!= }.freeze

      # The comparisons that ask which is bigger.
      ORDERS = %i[< <= > >=].freeze
      # +number+, a played whole number, compared by +name+ (ORDERS) with +fraction+, one the game
      # works out. As with a known fraction, `n <= x` holds just where `n <= x.floor` does, and
      # `n < x` where `n <= (x - one step).floor` does (the step is the smallest the fraction
      # holds), so no number is widened past what the console holds and nothing is added to a
      # number that may be at the top of its range.
      def compared_with_played_fraction(builder, number, name, fraction)
        bits = fraction.fraction_bits
        floor = -> { DSL::Value.new(builder, IR::Build.shift_right(fraction.node, bits)) }
        below = lambda do
          DSL::Value.new(builder, IR::Build.shift_right(IR::Build.binop(:-, fraction.node, IR::Build.int(1)), bits))
        end
        case name
        when :< then number <= below.call
        when :<= then number <= floor.call
        when :> then number > floor.call
        else number > below.call
        end
      end

      # +number+, a played whole number, compared by +name+ with +other+. A known fraction is the
      # whole number either side of it: `n < 1.5` holds just where `n < 2` does, and `n == 1.5` never
      # holds. A fraction the game works out, or one that is no number (Infinity), is not built yet.
      def compared_with_fraction(builder, number, name, other, place)
        return compared_with_fraction(builder, other, COMPARISONS.fetch(name), number, place) if number.is_a?(Float) ||
                                                                                                 (number.is_a?(DSL::Value) && number.fraction?)
        return compared_with_played_fraction(builder, number, name, other) if other.is_a?(DSL::Value) && other.fraction? && ORDERS.include?(name)

        unless number.is_a?(DSL::Value) && other.is_a?(Float) && other.finite?
          raise Refused.not_built_yet(place, "`#{name}` between a whole number and a fraction, one of them worked out as the game plays (write both as fractions with `.to_f`, or both as whole numbers with `.to_i`),")
        end

        return beyond_every_number(name, other.positive?) if other > IR::Int32::MAX || other < IR::Int32::MIN

        whole = other == other.floor ? other.to_i : nil
        case name
        when :< then number < other.ceil
        when :<= then number <= other.floor
        when :> then number > other.floor
        when :>= then number >= other.ceil
        when :== then whole ? number == whole : false
        else whole ? number != whole : true
        end
      end

      # A number the game keeps compared by +name+ with one past every one it can hold,
      # +above+ them or below: the same answer whatever the number, and never a number past 32 bits
      # handed to the game, where it would wrap.
      def beyond_every_number(name, above)
        case name
        when :<, :<= then above
        when :>, :>= then !above
        when :==, :===, :eql?, :equal? then false
        else true
        end
      end

      # Does +name+ round as the game set rather than as Ruby's own does on known numbers? Only `/`
      # and `%`: `div` and `modulo` are Ruby's floor division whatever the game set, as in Ruby.
      def rounds_toward_zero?(settings, name) = settings.division == :toward_zero && %i[/ %].include?(name)

      # `receiver.clamp(...)`: the number the game works out, or a whole number known while
      # building held to ends one of which the game works out (`9.clamp(low, 20)`), which is that
      # number as the game's own.
      def clamp_call(builder, receiver, arguments, place, in_library)
        return clamp(builder, receiver, arguments, place, in_library) if receiver.is_a?(DSL::Value)
        return NONE unless receiver.is_a?(Integer) && arguments.any? { |each| number?(each) }

        known = DSL::Value.new(builder, IR::Build.int(receiver))
        clamp(builder, known, arguments, place, in_library)
      end

      # `number.clamp(lo, hi)`, `clamp(lo..hi)`, or a Range of one end (`clamp(..top)`): one held
      # number, the missing end the farthest a whole number reaches, so the lowering's test of
      # it never holds. An exclusive Range is Ruby's ArgumentError, a stop where the line runs, and
      # so are ends out of order (#stop_on_ends_out_of_order).
      def clamp(builder, number, arguments, place, in_library = false)
        low, high =
          case arguments
          in [low, high] then [low, high]
          in [Range => range] then range_ends(builder, range.begin, range.end, range.exclude_end?, place)
          in [Walk::PlayedRange => range] then range_ends(builder, range.low, range.high, range.exclusive, place)
          else raise Refused.not_built_yet(place, "`clamp` given #{arguments.size} arguments")
          end
        other = [low, high].find { |each_end| !each_end.nil? && !each_end.is_a?(Numeric) && !number?(each_end) }
        raise Refused.not_built_yet(place, "`clamp` given #{Kinds::Variable.class_words(other)}") if other
        stop_on_ends_out_of_order(builder, low, high, place, in_library)
        number.clamp(*PastNumbers.clamp_ends(number, low, high, place))
      end

      # Ruby's ArgumentError for a clamp whose low end is above its high end: a stop where the line
      # runs, on every pass where the ends are known, and on the passes they are out of order where
      # the game works one out. The stop under played ends is not warned of where the line is in
      # the library (+in_library+): the game's author cannot change it.
      def stop_on_ends_out_of_order(builder, low, high, place, in_library = false)
        return if low.nil? || high.nil?

        message = "#{place}: min argument must be less than or equal to max argument (ArgumentError)"
        return builder.stop_here!(message) if low.is_a?(Numeric) && high.is_a?(Numeric) && low > high
        return unless Kinds.played?(low) || Kinds.played?(high)

        out_of_order = low.is_a?(DSL::Value) ? low > high : high < low
        out_of_order.record_branch { builder.record_stop(message, checked: in_library) }
      end

      # Ruby's `<=>` of two numbers, one or both played: 1, 0 or -1 as a played number. A known
      # number on the left is the played one's answer turned round. Where one side is a place that
      # holds a number or something else (Kinds::Mixed) the answer is nil where it holds something
      # else, as Ruby's is, and so it is a number that may be nil. A side that is no number at all
      # gives nil; one the compiler cannot read the kind of is not answered.
      def order(builder, one, other)
        return mixed_order(builder, one, other) if [one, other].any?(Kinds::Mixed)
        return nil if [one, other].any? { |given| given.nil? || given.is_a?(Symbol) || given.is_a?(String) || given.is_a?(Kinds::State) || given.is_a?(DSL::Condition) || true.equal?(given) || false.equal?(given) }
        return NONE unless [one, other].all? { |given| given.is_a?(Numeric) || given.is_a?(DSL::Value) }
        return one.sign_against(other) if one.is_a?(DSL::Value)

        -other.sign_against(one)
      end

      # `<=>` where +one+ or +other+ is a Mixed place: nil unless it holds a whole number now.
      def mixed_order(builder, one, other)
        mixed, plain = one.is_a?(Kinds::Mixed) ? [one, other] : [other, one]
        raise Refused.not_built_yet(nil, "`<=>` of a place that may hold a fraction") if mixed.fraction?

        return nil if [plain.nil?, plain.is_a?(Symbol), plain.is_a?(String), plain.is_a?(Kinds::State)].any?
        return NONE unless plain.is_a?(Numeric) || plain.is_a?(DSL::Value)

        found = builder.hidden_variable(:copy)
        absent = builder.hidden_variable(:copy)
        found.write_value(0)
        absent.write_value(1)
        mixed.number_test.open_branch
        found.write_value(one.is_a?(Kinds::Mixed) ? order(builder, mixed.number, plain) : order(builder, plain, mixed.number))
        absent.write_value(0)
        builder.close_branch
        Kinds::OrNil.new(:number, found, absent: absent)
      end

      # The bigger (+name+ :max) or smaller (:min) of two whole numbers, one or both played: the
      # played one held from the other to the farthest a whole number reaches, one compare.
      def extreme(one, other, name)
        return name == :max ? [one, other].max : [one, other].min unless Kinds.played?(one) || Kinds.played?(other)

        number, bound = one.is_a?(DSL::Value) ? [one, other] : [other, one]
        return PastNumbers.extreme(number, bound, name) if PastNumbers.past?(bound, number)

        name == :max ? number.clamp(bound, IR::Int32::MAX) : number.clamp(IR::Int32::MIN, bound)
      end

      def range_ends(builder, low, high, exclusive, place)
        builder.stop_here!("#{place}: cannot clamp with an exclusive range (ArgumentError)") if exclusive && !high.nil?
        [low, high]
      end

      # `number[bit]`: 1 where bit +bit+ of +number+ is set, else 0, as a shift and a mask. A bit
      # written out below 0 is 0, as Ruby answers, and one past the top is the sign bit, which Ruby
      # fills a number with on the left.
      def bit_of(number, bit)
        return 0 if bit.is_a?(Integer) && bit.negative?

        bit = bit.clamp(..31) if bit.is_a?(Integer)
        (number >> bit) & 1
      end

      # A test of +mask+'s bits in +number+, one mask and one compare: `anybits?` any of them set,
      # `allbits?` every one, `nobits?` none.
      def bits_test(number, name, mask)
        kept = number & mask
        case name
        when :anybits? then kept != 0 # rubocop:disable Style/NumericPredicate -- the game's test
        when :allbits? then kept == mask
        else kept == 0 # rubocop:disable Style/NumericPredicate -- the game's test
        end
      end

      # Is a played whole number worked out with a fraction? Ruby's answer is a Float, which a
      # place of whole numbers cannot hold, and the handle's own operator refuses it.
      def whole_with_fraction?(receiver, arguments)
        return false unless arguments.size == 1

        sides = [receiver, arguments.first]
        sides.any? { |given| given.is_a?(DSL::Value) && !given.fraction? && !given.boolean? } &&
          sides.any? { |given| given.is_a?(Float) || (given.is_a?(DSL::Value) && given.fraction?) }
      end

      # `==` or `!=` of +receiver+ and its one argument: false or true where one is a number and the other no number, and
      # a Symbol on the left of a played value that holds names asked the value's way round, which Ruby answers alike.
      def equality(receiver, name, arguments)
        return NONE unless arguments.size == 1

        other = arguments.first
        return name == :== ? other == receiver : other != receiver if receiver.is_a?(Symbol) && other.is_a?(DSL::Value) && other.names

        number_and_other?(receiver, other) ? name == :!= : NONE
      end

      # Is one of +one+ and +other+ a number the game works out and the other a known value that is
      # no number (true, false, nil, a Symbol, an Array)? Ruby's `==` of the two is always false. A played
      # value that holds names (a `var` or a pool field given a Symbol) is no number against a Symbol: the
      # handle's own `==` compares the name.
      def number_and_other?(one, other)
        [[one, other], [other, one]].any? do |number, known|
          number?(number) && !(number.names && known.is_a?(Symbol)) && (Kinds.of(known) == :flag || known.nil? || known.is_a?(Walk::PlayedRange) || NO_NUMBERS.any? { |kind| known.is_a?(kind) })
        end
      end

      # The kinds of known value that are no number.
      NO_NUMBERS = [Symbol, String, Array, Hash, Range, TrueClass, FalseClass].freeze

      # The operators of Ruby's numbers that take a number alone.
      TAKE_NUMBER = %i[+ - * / % ** & | ^ << >> div modulo remainder < <= > >=].freeze

      # Is +given+ a number the game works out?
      def number?(given) = given.is_a?(DSL::Value) && !given.boolean?

      # A number the game works out, given what is no number: a name to the handle's own operators, and an error to
      # Ruby's. The game stops with Ruby's words where Ruby knows them while building, and other values are refused.
      def refuse_no_number!(builder, number, name, other, place)
        raise Refused.not_built_yet(place, "`#{name}` of a number and true or false") if other.is_a?(DSL::Condition)
        raise Refused.not_built_yet(place, "`#{name}` of a number and #{Kinds::Variable.class_words(other)}") if Kinds::MadeVariable.keepable?(other)
        return unless NO_NUMBERS.any? { |kind| other.is_a?(kind) }

        begin
          Calls.apply(number.fraction? ? 0.0 : 0, name, [other], {})
        rescue StandardError => e
          builder.stop_here!("#{place}: #{e.message} (#{e.class})")
        end
      end

      # Are +receiver+ and its one argument whole numbers?
      def whole?(receiver, arguments)
        arguments.size == 1 && [receiver, arguments.first].all? do |given|
          given.is_a?(Integer) || (given.is_a?(DSL::Value) && !given.fraction? && !given.boolean?)
        end
      end

      # `number.nonzero?`: the number, or nil where it is 0, kept as the number and
      # whether it is nil (Kinds::OrNil).
      def nonzero(builder, number)
        kept = builder.hidden_variable(:copy, like: number)
        kept.write_value(number)
        absent = builder.hidden_variable(:copy)
        absent.write_value(0)
        (number == 0).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        absent.write_value(1)
        builder.close_branch
        Kinds::OrNil.new(number.fraction? ? :fraction : :number, kept, absent: absent)
      end

      # `number.size`: the bytes of the machine word Ruby keeps a whole number in, 8 for every
      # number the console keeps.
      def whole_number_size(number)
        number.discard!
        8
      end

      # How many bits `number.bit_length` counts: the number's own bits where it is 0 or more, and
      # those of its complement (`~number`) below 0, as Ruby does. Shifting right 32 times
      # reaches 0.
      def bit_length(builder, number)
        left = builder.hidden_variable(:copy)
        count = builder.hidden_variable(:copy)
        left.write_value(number)
        (number < 0).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        left.write_value(~number)
        builder.close_branch
        count.write_value(0)
        builder.repeat(32, stop_when: left == 0) do
          count.write_value(count + 1)
          left.write_value(left >> 1)
        end
        count
      end

      # `number.ceildiv(divisor)`: the floor division of the negated number, negated.
      def ceildiv(builder, number, divisor, place)
        negated = -handle(number, divisor)
        -divide(builder, :floor, negated, divisor, place)
      end

      # Is +given+ a whole number, known or the game's?
      def whole_number?(given) = given.is_a?(Integer) || (given.is_a?(DSL::Value) && !given.fraction? && !given.boolean?)

      def whole_argument?(arguments)
        arguments.one? && (arguments.first.is_a?(Integer) || (arguments.first.is_a?(DSL::Value) && !arguments.first.fraction? && !arguments.first.boolean?))
      end

      # `Integer.sqrt(number)`: the biggest whole number whose square is no more than +number+. The
      # answer is built bit by bit from 2 ** 15 down, and a bit is kept where its square still fits,
      # tested as `bit <= number / bit` so no square passes 32 bits. Below 0 the game stops, as Ruby
      # raises Math::DomainError.
      def integer_sqrt(builder, number, place)
        message = "#{place}: Numerical argument is out of domain - \"isqrt\" (Math::DomainError)"
        builder.stop_here!(message) if number.is_a?(Integer) && number.negative?
        (number < 0).record_branch { builder.record_stop(message) } if number.is_a?(DSL::Value) # rubocop:disable Style/NumericPredicate -- the game's test
        root = builder.hidden_variable(:copy)
        bit = builder.hidden_variable(:copy)
        trial = builder.hidden_variable(:copy)
        root.write_value(0)
        bit.write_value(1 << 15)
        builder.repeat(16) do
          trial.write_value(root + bit)
          (trial <= (number / trial)).open_branch
          root.write_value(trial)
          builder.close_branch
          bit.write_value(bit >> 1)
        end
        root
      end

      # The most rounds Euclid's steps take on two 32-bit numbers: the numbers shrink at least as
      # fast as Fibonacci's grow, and the 47th of those passes 2 ** 31.
      MOST_GCD_ROUNDS = 46

      # `number.gcd(other)` of whole numbers, one at least that the game works out: Euclid's
      # steps on their sizes, which leave the greatest common divisor, and 0 where both are 0.
      def gcd(builder, number, other)
        larger = builder.hidden_variable(:copy)
        smaller = builder.hidden_variable(:copy)
        rest = builder.hidden_variable(:copy)
        larger.write_value(number.abs)
        smaller.write_value(other.abs)
        builder.repeat(MOST_GCD_ROUNDS, stop_when: smaller == 0) do
          rest.write_value(larger % smaller)
          larger.write_value(smaller)
          smaller.write_value(rest)
        end
        larger
      end

      # `number.lcm(other)` of whole numbers, one at least that the game works out: the sizes
      # multiplied, divided by their greatest common divisor, and 0 where either is 0.
      def lcm(builder, number, other)
        divisor = gcd(builder, number, other)
        least = builder.hidden_variable(:copy)
        least.write_value(0)
        (divisor != 0).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        least.write_value((number.abs / divisor) * other.abs)
        builder.close_branch
        least
      end

      # `number.fdiv(divisor)` of whole numbers, one at least that the game works out: both as
      # fractions, divided, which Ruby's answer is (a Float).
      def fdiv(builder, number, divisor, place)
        as_fraction = lambda do |side|
          next side.to_f if side.is_a?(Integer)

          Fractions.fraction?(side) ? side : Fractions.to_f(builder, side, place)
        end
        Fractions.answer(builder, as_fraction.call(number), :/, as_fraction.call(divisor), place)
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
