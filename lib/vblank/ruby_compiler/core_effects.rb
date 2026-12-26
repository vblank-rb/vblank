# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Which core methods are pure: run for real while building when every input is known, so their
    # answer is known and costs the console nothing (`size = 8 * 2` is 16 in the cartridge).
    #
    # This holds the operators on numbers, names and yes or no values that a small game needs. It
    # grows into the one table of core methods, pure, changing their receiver, or drawing a random
    # number, keyed by class and method, that replaces today's CallChanges and ItemQuestions.
    module CoreEffects
      COMPARING = %i[== != < > <= >= <=> between? clamp].freeze
      NUMBER_OPERATORS = [*COMPARING, :+, :-, :*, :/, :%, :**, :div, :modulo, :remainder, :fdiv, :divmod, :-@, :+@, :abs, :zero?, :positive?, :negative?].freeze

      # What any of these classes is asked of itself.
      KIND_QUESTIONS = %i[nil? is_a? kind_of?].freeze

      # Whether it is the same object as another, or equal to one of its kind: known of a value that is
      # one object wherever it is written.
      SAMENESS = %i[equal? eql? ===].freeze

      # How a number is made whole, or a fraction.
      ROUNDING = %i[to_i to_f floor ceil round truncate].freeze

      # The pure methods, by the class they are asked of.
      PURE = {
        Integer => [*NUMBER_OPERATORS, *KIND_QUESTIONS, *SAMENESS, *ROUNDING, :&, :|, :^, :<<, :>>, :~, :even?, :odd?, :anybits?, :allbits?, :nobits?,
                    :succ, :pred, :gcd, :lcm, :pow, :bit_length, :to_s, :ord, :chr, :size, :inspect,
                    :digits, :nonzero?, :ceildiv].freeze,
        Float => [*NUMBER_OPERATORS, *KIND_QUESTIONS, *ROUNDING, :nan?, :finite?, :infinite?].freeze,
        Symbol => [*KIND_QUESTIONS, *SAMENESS, :==, :!=, :to_s, :to_sym, :size, :length, :inspect].freeze,
        String => [*KIND_QUESTIONS, :==, :!=, :size, :length, :+, :*, :upcase, :downcase, :reverse, :include?, :start_with?, :end_with?, :empty?,
                   :ord, :to_s, :to_sym, :to_i, :chars, :bytes, :[], :byteslice, :getbyte, :delete_prefix, :delete_suffix, :bytesize, :strip, :lstrip, :rstrip, :b, :inspect, :+@, :-@].freeze,
        TrueClass => [*KIND_QUESTIONS, *SAMENESS, :==, :!=, :&, :|, :^, :inspect].freeze,
        FalseClass => [*KIND_QUESTIONS, *SAMENESS, :==, :!=, :&, :|, :^, :inspect].freeze,
        NilClass => [*KIND_QUESTIONS, *SAMENESS, :==, :!=, :inspect].freeze
      }.freeze

      # Whether it is the same object as another, where `==` is Ruby's own and asks just that.
      IDENTITY = %i[== != equal?].freeze

      # The pure methods of VBlank's own values that never change once made, by class: a font's measures, and which
      # sprite a sprite is (`thing == hero` in a `draw_in_order` block).
      LIBRARY_READERS = { Graphics::Font => %i[height spacing width cell_w text_width].freeze, DSL::HardwareSprite => IDENTITY,
                          DSL::Sprite => IDENTITY }.freeze

      # The functions of VBlank's colour module that turn written numbers and names into a colour
      # number.
      COLOR_FUNCTIONS = %i[rgb rgb8 resolve].freeze

      # The functions of the fonts module that find a font by a name written out, or list the
      # names. The fonts are registered while the game is set up, so they answer the same on every
      # pass.
      FONT_FUNCTIONS = %i[get find names].freeze

      # The pure methods of an Array whose items are all numbers or nil. Of any other Array they may call
      # a game's own `<=>` or `==`, which is per-frame code.
      ARRAY_OF_NUMBERS = %i[max min minmax sum size length first last include? count index].freeze

      # The operators `reduce` and `inject` may join numbers with by name, each Ruby's own.
      JOINING_OPERATORS = %i[+ - * / % ** & | ^ << >> gcd lcm].freeze

      # The pure methods of an Array made of words (#words?): its items' own `==`, `hash` and `<=>` are Ruby's.
      ARRAY_OF_WORDS = %i[== != eql? include? index count first last dig join & | - difference intersection union intersect? uniq tally].freeze

      # The questions of an Array that a class may be given in place of a block (`steps.all?(Integer)`): each item is
      # asked only the class's `===`, which is Ruby's own where the class is one of Ruby's.
      ARRAY_PATTERN_QUESTIONS = %i[all? any? none? one?].freeze

      # The pure reads of a Hash made of words, given words.
      HASH_READS = %i[[] fetch key? include? dig size length empty? keys values].freeze

      # The pure methods of any Array, which cut, join, turn and measure it and ask no item.
      ARRAY_SHAPE = %i[drop take rotate + [] size length empty? first last to_a].freeze

      # The pure methods of a Range from one whole number to another, or of one with an end left out where
      # they count nothing: a count of those may never end, and other ends may call a game's own `<=>`.
      RANGE_ENDS = %i[begin end min max first last include? member? cover? === == != eql? exclude_end?].freeze
      RANGE_COUNTS = %i[size count sum].freeze

      # The reads of a port's Facts (VBlank::Original::Facts): what the files held when it was made, frozen all the way down,
      # so a read answers the same on every build. It is named where it is used, since the original's files load after this one.
      FACTS_READS = %i[of measured files written_by_hand?].freeze

      # The reads of a port's Labels (VBlank::Original::Labels) by a name, which never change.
      LABELS_READS = %i[offset address include?].freeze

      module_function

      # What `number.size` answers in a game: the number's bytes, and 8 where it needs fewer, as a
      # 64-bit Ruby answers. The Ruby building the game answers 4 for a small number on Windows,
      # and a game builds the same on every machine.
      # Setup is plain Ruby, so a `size` asked there is still the building machine's own.
      def integer_bytes(number) = [(number.abs.bit_length + 7) / 8, 8].max

      # Is +receiver+ a port's Labels? Asked by the class's name, since only a game that reads an
      # original loads it.
      def labels?(receiver) = receiver.class.name == "VBlank::Original::Labels"

      # Is +name+ asked of +receiver+, given +arguments+, a pure core method? `!` is, of every class here: a game's
      # object may have a `!` of its own, which is walked.
      def pure?(receiver, name, arguments = [])
        return true if asks_kind_only?(receiver, name)

        if receiver.instance_of?(Array)
          return true if ARRAY_SHAPE.include?(name)
          return true if ARRAY_OF_WORDS.include?(name) && words?(receiver) && arguments.all? { |given| words?(given) }
          return true if ARRAY_PATTERN_QUESTIONS.include?(name) && words?(receiver) && arguments.one? && rubys_class?(arguments.first)

          return pure_of_numbers?(receiver, name, arguments) if receiver.all? { |item| item.nil? || item.is_a?(Numeric) }

          return false
        end

        return COLOR_FUNCTIONS.include?(name) && arguments.all? { |given| written_out?(given) } if receiver.equal?(Graphics::Color)
        return FONT_FUNCTIONS.include?(name) && arguments.all? { |given| written_out?(given) } if receiver.equal?(Graphics::Fonts)
        return pure_of_range?(receiver, name) if receiver.instance_of?(Range)
        return HASH_READS.include?(name) && words?(receiver) && arguments.all? { |given| words?(given) } if receiver.instance_of?(Hash)
        return true if name == :nil? && library_value?(receiver)
        return FACTS_READS.include?(name) if receiver.instance_of?(Original::Facts)
        return LABELS_READS.include?(name) && arguments.all? { |given| written_out?(given) } if labels?(receiver)

        return arguments.one? && arguments.first.is_a?(Integer) if receiver.equal?(Integer) && name == :sqrt
        return class_sameness?(receiver, name, arguments) if receiver.instance_of?(Class) || receiver.instance_of?(Module)

        # The bit of a number, `number[bit]`; a length or a Range given is left to the walk.
        return arguments.one? && arguments.first.is_a?(Integer) if receiver.is_a?(Integer) && name == :[]

        kept = PURE[receiver.class] || LIBRARY_READERS[receiver.class] or return false

        name == :! || kept.include?(name)
      end

      # Can Ruby answer +name+ of +numbers+, an Array of numbers and nil, while building?
      def pure_of_numbers?(numbers, name, arguments)
        case name
        when :reduce, :inject then joining_named?(arguments)
        when :<=> then arguments.one? && arguments.first.instance_of?(Array) && arguments.first.all?(Numeric)
        else ARRAY_OF_NUMBERS.include?(name)
        end
      end

      # Are +arguments+ a `reduce` by an operator's name, with a number to start from or none?
      def joining_named?(arguments)
        *start, operator = arguments
        start.size <= 1 && start.all?(Numeric) && JOINING_OPERATORS.include?(operator)
      end

      # Is one of CLASS_QUESTIONS asked of +receiver+, a class or a module, given another, and left
      # as Ruby has it? Or `respond_to?`, given a Symbol? A class that answers in its own way is
      # walked.
      def class_sameness?(receiver, name, arguments)
        return class_respond_to?(receiver, arguments) if name == :respond_to?

        (CLASS_QUESTIONS.include?(name) && arguments.one? && arguments.first.is_a?(Module) &&
          [BasicObject, Kernel, Module].include?(receiver.singleton_class.instance_method(name).owner))
      end

      # Whether a class or a module is the same as, below or above another: `kind < Spoken`, the
      # answer fixed once the game is built, since a game does not change a class as it plays.
      CLASS_QUESTIONS = %i[== != equal? < <= > >=].freeze

      # `kind.respond_to?(:name)` of a class or a module, given one Symbol: whether it answers
      # a method of that name, which a game does not change as it plays. A class that answers
      # it in its own way is walked.
      def class_respond_to?(receiver, arguments)
        owner = receiver.singleton_class.instance_method(:respond_to?).owner
        arguments.one? && arguments.first.is_a?(Symbol) && [Kernel, Object, BasicObject].include?(owner)
      end

      # Is +given+ a number or a name, one that is the same on every pass?
      def written_out?(given) = given.is_a?(Integer) || given.is_a?(Symbol) || given.is_a?(String)

      # Is `is_a?`, `kind_of?` or `nil?` asked of an Array, a Hash or a Range written out? Its class
      # is the same on every pass.
      def asks_kind_only?(receiver, name)
        [Array, Hash, Range].any? { |kind| receiver.instance_of?(kind) } && KIND_QUESTIONS.include?(name)
      end

      # Is +receiver+ one of VBlank's own values, a handle a verb gave setup (a status bar, a list of sounds) or a
      # font, whose `nil?` is Kernel's? Asked as the game plays, it answers what it answered in setup: a game tests
      # whether setup made one (`return if @effects.nil?`). A number the game works out is VBlank's too, and is not
      # one: it stands for the Integer it holds as the game plays.
      def library_value?(receiver)
        receiver.class.name.to_s.start_with?("VBlank::") && !Kinds.played?(receiver) &&
          receiver.class.instance_method(:nil?).owner.equal?(Kernel)
      end

      # The methods that ask their arguments nothing.
      ASK_NOTHING = [:equal?, *KIND_QUESTIONS, :!].freeze

      # What any other may ask one for: itself as a number or text, or how it compares.
      ASKED_OF_ARGUMENTS = %i[respond_to? respond_to_missing? method_missing coerce to_int to_f to_r to_str to_ary == eql? === <=>].freeze

      # The owners of the methods that are no game's.
      RUBYS_OWN = [BasicObject, Object, Kernel, Module, Struct, Data, Comparable].freeze

      def asks_nothing?(name) = ASK_NOTHING.include?(name)

      # May a core method handed +given+, a value known while building, be answered by a method of the game's own?
      def answers_its_own_way?(given)
        return false if [*PURE.keys, Array, Hash, Range].any? { |kind| given.instance_of?(kind) }

        ASKED_OF_ARGUMENTS.any? do |name|
          owner = Kernel.instance_method(:method).bind_call(given, name).owner # rubocop:disable VBlank/ReachAround -- whose method an object has
          !RUBYS_OWN.include?(owner)
        rescue NameError
          false
        end
      end

      # Is +value+ made of words: a number, a String, a Symbol, true, false or nil, or an Array or a Hash of those,
      # whose `==`, `hash` and `<=>` are Ruby's own and ask nothing of the game?
      def words?(value)
        case value
        when Integer, Float, String, Symbol, true, false, nil then true
        when Array then value.instance_of?(Array) && value.all? { |item| words?(item) }
        when Hash then value.instance_of?(Hash) && value.default_proc.nil? && value.all? { |key, item| words?(key) && words?(item) }
        else false
        end
      end

      # The classes of the words (#words?) and those they are made from, whose `===` is Module's own.
      WORD_CLASSES = [Integer, Float, Numeric, String, Symbol, Array, Hash, TrueClass, FalseClass, NilClass, Object,
                      BasicObject, Comparable].freeze

      # Is +given+ one of WORD_CLASSES?
      def rubys_class?(given) = WORD_CLASSES.any? { |kind| kind.equal?(given) }

      def pure_of_range?(range, name)
        ends = [range.begin, range.end]
        return true if KIND_QUESTIONS.include?(name) || name == :!
        return false unless ends.all? { |each_end| each_end.nil? || each_end.is_a?(Integer) }

        counted = RANGE_COUNTS.include?(name) || %i[reduce inject].include?(name)
        RANGE_ENDS.include?(name) || (counted && ends.none?(&:nil?))
      end
    end
  end
end
