# frozen_string_literal: true

require "date"

module VBlank
  module RubyCompiler
    # Random, Time, Date and DateTime in per-frame code, stood in for by what the console has
    # (docs/plain-ruby-compiler/constants-and-stand-ins.md,
    # "Stand-ins"). In setup the classes are Ruby's own.
    #
    # A `Random` is the game's own random numbers (the `rand` verb, `.claude/dsl/randomness.md`), and `rand` on one
    # draws from them. The console has one stream, so a game may use one `Random`. A `Random` made in setup starts the
    # stream at its seed, before the game runs. One made in per-frame code is a new generator each pass, as in Ruby:
    # the stream is seeded where `Random.new(seed)` is written. The `rand` every object has,
    # `Kernel.rand` and `Random.rand` draw from the same stream.
    #
    # `Time.now`, `Time.new`, `Date.today` and `DateTime.now` read the console's clock
    # (`.claude/dsl/clock.md`). A method is accepted only where the clock gives Ruby's answer for it. Everything else
    # is refused in words, naming the method.
    module StandIns
      # A moment of the console's clock: +kind+ is Time, Date or DateTime.
      Reading = Data.define(:kind)

      # A `Random` made in per-frame code, at +place+ ("game.rb:42").
      Generator = Data.define(:place)

      CLASS_NAMES = %i[Random Time Date DateTime].freeze

      # What each class's methods read from the clock, by the name Ruby gives it.
      DATE_READS = { year: :year, month: :month, mon: :month, day: :day, mday: :day, wday: :weekday }.freeze
      TIME_READS = DATE_READS.merge(hour: :hour, min: :minute, sec: :second).freeze
      DATE_TIME_READS = TIME_READS.merge(minute: :minute, second: :second).freeze
      READS = Ractor.make_shareable({ Time => TIME_READS, Date => DATE_READS, DateTime => DATE_TIME_READS })

      # The method that reads the clock for each class, written as the game writes it.
      NOW = Ractor.make_shareable({ Time => %i[now new], Date => %i[today], DateTime => %i[now] })

      # The most a draw can span: a fraction below 1 is drawn in two halves of this.
      HALF_FRACTION = 1 << (DSL::Fraction::DEFAULT_BITS - 1)

      module_function

      # The class +name+ names from code written inside +nesting+, where it is one of the four and Ruby's own.
      def class_named(name, nesting)
        return unless CLASS_NAMES.include?(name)

        owner = nesting.find { |mod| mod.const_defined?(name, false) } || nesting.first || Object
        found = owner.const_get(name)
        found if [Random, Time, Date, DateTime].any? { |kind| found.equal?(kind) }
      end

      # Does the constant +name+, written inside +nesting+, name +mod+ itself, as Ruby looks it up?
      def names_module?(name, nesting, mod)
        owner = nesting.find { |each| each.const_defined?(name, false) } || nesting.first || Object
        owner.const_defined?(name) && owner.const_get(name).equal?(mod)
      end

      # Does +receiver+ answer to a stand-in?
      def answers?(receiver)
        case receiver
        when Module then [Random, Time, Date, DateTime].any? { |kind| receiver.equal?(kind) }
        else receiver.is_a?(Reading) || receiver.is_a?(Generator) || receiver.instance_of?(Random)
        end
      end

      # Does the console the +builder+ builds for keep the date and time in its clock?
      def clock_keeps_date?(builder) = builder.console.clock_keeps_date

      # The methods of Random that are answered.
      module Walking
        private

        def stand_in_call(node, receiver, name, arguments, keywords)
          return stand_in_class_call(node, receiver, name, arguments, keywords) if receiver.is_a?(Module)
          return stand_in_reading_call(node, receiver, name, arguments, keywords) if receiver.is_a?(StandIns::Reading)

          stand_in_random_call(node, receiver, name, arguments, keywords)
        end

        def stand_in_refusal(node, what, why, fix)
          raise Refused.at(place(node), what, why: why, fix: fix)
        end

        # --- the class's own methods ---

        def stand_in_class_call(node, kind, name, arguments, keywords)
          # `Random.rand` raises for 0, a number below it and nil, where `Kernel.rand` draws, so it
          # is asked as a `Random` of the game's is.
          return stand_in_random_call(node, nil, name, arguments, keywords) if kind.equal?(Random) && name == :rand
          return stand_in_random_new(node, name, arguments, keywords) if kind.equal?(Random)

          reads = StandIns::NOW.fetch(kind)
          return stand_in_clock_reading(node, kind, name) if reads.include?(name) && arguments.empty? && keywords.empty?

          if name == :new && kind.equal?(Time)
            stand_in_refusal(node, "`Time.new` with a date given",
                             "The console's clock tells only the time now.",
                             "To fix this, use `Time.now`.")
          end
          stand_in_refusal(node, "`#{kind.name}.#{name}`",
                           "The console's clock tells only the date and time now.",
                           "To fix this, use `#{kind.name}.#{reads.first}`.")
        end

        def stand_in_random_new(node, name, arguments, keywords)
          unless name == :new
            stand_in_refusal(node, "`Random.#{name}`",
                             "The console draws its random numbers from one stream that the game seeds itself.",
                             "To fix this, make one with `Random.new(seed)` and call `rand` on it.")
          end
          if arguments.empty? && keywords.empty?
            stand_in_refusal(node, "`Random.new` with no seed",
                             "Ruby seeds it from the computer. The console has no such seed, and the game would play differently each time.",
                             "To fix this, give a seed, such as `Random.new(7)`.")
          end
          seed = arguments.first
          unless arguments.one? && keywords.empty? && (seed.is_a?(Integer) || seed.is_a?(DSL::Value))
            stand_in_refusal(node, "`Random.new` with that seed",
                             "The console takes a whole number as a seed.",
                             "To fix this, give one whole number, such as `Random.new(7)`.")
          end
          note_random_source(node, place(node))
          verb_call(node, @builder, :seed, [seed], {})
          StandIns::Generator.new(place: place(node))
        end

        # +node+ reads the clock as a +kind+. Ruby's `Time.now` always has an answer, so a cartridge with no clock, or
        # a clock never set, stops the game in words: a time of zeros is not an answer.
        def stand_in_clock_reading(node, kind, name)
          unless StandIns.clock_keeps_date?(@builder)
            stand_in_refusal(node, "`#{kind.name}.#{name}`",
                             "The clock of this console keeps no date, or the console has no clock.",
                             "To fix this, read the time with `clock` where the console has one, or ask the player for it.")
          end
          clock = @builder.clock
          (!(clock.present? && clock.set?)).record_branch do
            @builder.record_stop("#{place(node)}: `#{kind.name}.#{name}` has no clock to read. The cartridge has no clock, " \
                                 "or its clock was never set. To fix this, ask `clock.present?` and `clock.set?` first.")
          end
          StandIns::Reading.new(kind: kind)
        end

        # --- what a moment answers ---

        def stand_in_reading_call(node, reading, name, arguments, keywords)
          kind = reading.kind
          field = StandIns::READS.fetch(kind)[name]
          unless field && arguments.empty? && keywords.empty?
            only_time = StandIns::DATE_TIME_READS.key?(name) && kind.equal?(Date)
            stand_in_refusal(node, "`#{name}` of a `#{kind.name}`",
                             only_time ? "A Date holds a day and no time of day." : "The console's clock keeps only the year, month, day, day of the week, hour, minute and second.",
                             only_time ? "To fix this, use `DateTime.now` or `Time.now`." : "To fix this, ask for one of those.")
          end
          stand_in_clock_field(@builder.clock, field)
        end

        def stand_in_clock_field(clock, field)
          case field
          when :year then clock.year
          when :month then clock.month
          when :day then clock.day
          when :weekday then clock.weekday
          when :hour then clock.hour
          when :minute then clock.minute
          when :second then clock.second
          end
        end

        # --- the game's own random numbers ---

        # Is +node+ a call of Ruby's own `rand`, on the object itself or on `Kernel`? The game
        # block's `rand` is the verb, a class of the game's may write one of its own, and a module
        # of the game's may be named `Kernel`.
        def kernel_rand?(node)
          return false unless node.name == :rand && node.block.nil?

          case node.receiver
          when nil, Prism::SelfNode then core_method?(@self, :rand, Kernel)
          when Prism::ConstantReadNode then StandIns.names_module?(node.receiver.name, @found.nesting, Kernel)
          when Prism::ConstantPathNode then node.receiver.parent.nil? && node.receiver.name == :Kernel
          end
        end

        def kernel_rand_call(node)
          arguments, keywords = arguments(node)
          draw_as_kernel(node, arguments, keywords)
        end

        # Draws as Kernel#rand does: a whole number counts from 0 whatever its sign, and 0, nil or
        # nothing gives a fraction. A `Random` of the game's is asked otherwise (#draw_random).
        def draw_as_kernel(node, arguments, keywords)
          unless keywords.empty? && arguments.size <= 1
            stand_in_refusal(node, "`rand` with more than one value", "Ruby's `rand` takes one number or range.",
                             "To fix this, give one whole number or a range of whole numbers.")
          end
          given = arguments.first
          given = given.abs if given.is_a?(Integer)
          draw_random(node, given, given.nil? || (given.is_a?(Integer) && given.zero?))
        end

        def stand_in_random_call(node, random, name, arguments, keywords)
          unless name == :rand && keywords.empty? && arguments.size <= 1
            stand_in_refusal(node, "`#{name}` of a `Random`",
                             "The console draws numbers only from its one stream, as whole numbers and fractions.",
                             "To fix this, use `rand`, with a whole number, a range, or nothing.")
          end
          register_random(node, random) if random.instance_of?(Random)
          draw_random(node, arguments.first, arguments.empty?)
        end

        # A Random made in setup: the stream starts at its seed, if setup has not drawn from it.
        def register_random(node, random)
          unless random == Random.new(random.seed)
            stand_in_refusal(node, "A `Random` whose numbers setup has drawn",
                             "The game draws from its own stream, which starts at the seed.",
                             "To fix this, draw from the `Random` only where the game plays, or make a new one.")
          end
          unless random.seed.is_a?(Integer) && random.seed.between?(IR::Int32::MIN, IR::Int32::MAX)
            stand_in_refusal(node, "A `Random` with that seed",
                             "The console keeps a seed in 32 bits, and a `Random` with no seed has a different one each time.",
                             "To fix this, make it with a seed, such as `Random.new(7)`.")
          end
          return if @builder.random_source&.first.equal?(random)

          note_random_source(node, random)
          @builder.start_random_numbers_at(random.seed)
        end

        # The game has one stream, so one source of numbers: a Random of setup's, or one place that makes one.
        def note_random_source(node, key)
          held = @builder.random_source
          if held && !(held.first.equal?(key) || (key.is_a?(String) && held.first == key))
            stand_in_refusal(node, "A second `Random`",
                             "A game has one stream of random numbers, and another `Random` would draw from the same one. " \
                             "It would not give the numbers Ruby gives it. The first is at #{held.last}.",
                             "To fix this, use one `Random`.")
          end
          @builder.note_random_source(key, place(node)) unless held
        end

        def draw_random(node, given, nothing)
          return stand_in_fraction(node) if nothing

          if given.is_a?(Integer)
            stand_in_refusal(node, "`rand` of #{given}", "Ruby needs a number above 0 here.", "To fix this, give a number above 0.") unless given.positive?
            given = 0...given
          end
          if given.is_a?(DSL::Value) || given.is_a?(Walk::PlayedRange)
            stand_in_refusal(node, "`rand` below a number the game changes",
                             "The console draws from a number the build knows.",
                             "To fix this, give a number that stays the same as the game plays, or keep a draw " \
                             "below it with `%`: `rand(1000) % n`.")
          end
          unless given.is_a?(Range)
            stand_in_refusal(node, "`rand` of #{Kinds::Variable.class_words(given)}",
                             "The console draws whole numbers from a number or a range, and a fraction from nothing.",
                             "To fix this, give a whole number or a range of whole numbers.")
          end
          verb_call(node, @builder, :rand, [given], {})
        end

        # A fraction from 0 up to, not counting, 1, of the console's 1/65536ths: even ones, from a draw of 15 bits.
        def stand_in_fraction(node)
          half = verb_call(node, @builder, :rand, [0...StandIns::HALF_FRACTION], {})
          doubled = IR::Build.binop(:*, DSL::Value.node_for(half), IR::Build.int(2))
          DSL::Value.new(@builder, doubled, fraction_bits: DSL::Fraction::DEFAULT_BITS)
        end
      end
    end
  end
end
