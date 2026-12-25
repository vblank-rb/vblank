# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
      # A value the game works out that is true or false at one moment and a whole number at
      # another, and nil where the place may hold it too (NIL): a place read that was given both
      # (`alive = true`, then `alive = hp`).
      #
      # ### What the console keeps
      #
      # Two variables: the number (a flag is 0 or 1 there, and a String is its number in the game's
      # table of Strings) and a byte beside it that says which kind the place holds now,
      # FLAG, NUMBER or WORDS. This is a pick over known kinds, as a Choice is a
      # pick over known objects: a read that depends on the kind is walked once for each, each on
      # its own side of a branch on the byte (MixedCalls). A flag has no `+`, so that side stops the
      # game in Ruby's words.
      #
      # Not a Data: two are compared only by which object they are, as OrNil is.
      #
      # Method: a tagged union, the byte beside the number being its tag.
      class Mixed
        # What the kind byte holds where the place holds true or false.
        FLAG = 0

        # What the kind byte holds where the place holds a whole number.
        NUMBER = 1

        # What the kind byte holds where the place holds nil, in a place that may.
        NIL = 2

        # What the kind byte holds where the place holds a String: the number's slot holds the
        # String's number then, one numbering for the whole game (PerFrameVerbs#words_number).
        WORDS = 3

        # What the kind byte holds where the place holds a Symbol: the number's slot holds the
        # Symbol's number then, the one a place that holds only Symbols keeps.
        SYMBOL = 5

        # What the kind byte holds where the place holds a fraction: the number's slot holds the
        # raw fixed-point number a fraction place keeps then (DSL::Fraction::DEFAULT_BITS fraction
        # bits). A whole number beside it is kept as it is, so 3 and 3.0 stay apart.
        FRACTION = 4

        # The kind of value each number of the byte beside the place's number says it holds.
        KIND_BY_TAG = { FLAG => :flag, NUMBER => :number, NIL => :nil, WORDS => :words, FRACTION => :fraction,
                        SYMBOL => :state }.freeze

        attr_reader :handle, :tag, :words

        # The place a String worked out from a read of this one is made from, nil where it has none.
        # Asked by the pop and shift of an Array (ArrayCalls#keep_mixed_item), which keep the item
        # as it was.
        attr_reader :source

        # +nilable+ where the place may hold nil too: its handle is 0 then, and its byte NIL.
        # +words+ are the Strings the place may hold, or nil where it holds none, and +source+ the
        # place (Variable) that a String worked out from a read of it is made from. +symbol+ where
        # the place may hold a Symbol.
        def initialize(builder, handle, tag, nilable: false, words: nil, source: nil, symbol: false, fraction: false, slots: [].freeze)
          @slots = slots
          @builder = builder
          @handle = handle
          @tag = tag
          @nilable = nilable
          @words = words
          @source = source
          @symbol = symbol
          @fraction = fraction
        end

        # What the kind byte holds for each kind that may be beside nil in a value handed on as a
        # Mixed (.of_or_nil).
        TAG_BESIDE_NIL = { flag: FLAG, number: NUMBER, words: WORDS, state: SYMBOL, fraction: FRACTION }.freeze

        # +value+, one that may be nil and otherwise is of one kind, as a place that keeps the kinds
        # it was given in a byte takes it: the byte says NIL where the value is nil, and its number
        # is 0 then. What says that the value is nil is 1 or 0, and that less one is a mask of every
        # bit where the value is there and of none where it is nil.
        def self.of_or_nil(builder, value)
          build = IR::Build
          held, absent = held_and_absent(builder, value)
          if absent.nil?
            # A flag that is nil is OrNil::NIL_FLAG, whose one bit is the byte's own for nil.
            builder.note_flag_byte
            number = build.binop(:&, held, build.int(1))
            tag = build.binop(:&, held.copy, build.int(OrNil::NIL_FLAG))
          else
            present = build.binop(:-, absent, build.int(1))
            number = build.binop(:&, held, present)
            tag = value_tag(kind_beside_nil(value), absent.copy, present.copy)
          end
          new(builder, *[number, tag].map { |node| DSL::Value.new(builder, node).tap(&:discard!) }, nilable: true, **kinds_held(value))
        end

        # The kinds .of_or_nil gives for +value+, with nothing recorded and no byte to ask.
        def self.kinds_of_or_nil(builder, value) = new(builder, value.handle, nil, nilable: true, **kinds_held(value))

        # The number +value+ holds, and what is 1 where it is nil and 0 where it is not, or nil for
        # a flag, whose number says it. A String or a Symbol is nil where its number is the one the
        # game gives nil.
        private_class_method def self.held_and_absent(builder, value)
          held = value.handle.node
          case kind_beside_nil(value)
          when :flag then [held, nil]
          when :number, :fraction
            # A read past the end of an Array is asked for nil from here on, as a place that may be
            # nil asks it.
            builder.nil_answers.note_asked(value.handle)
            [held, value.absent.node]
          else
            value.consume! if value.is_a?(Words)
            nil_number = value.is_a?(Words) ? builder.words_number(nil, nil) : builder.nil_state_number
            absent = builder.hidden_variable(:copy)
            absent.write_value(0)
            DSL::Condition.new(builder, IR::Build.binop(:==, held.copy, IR::Build.int(nil_number))).record_branch { absent.write_value(1) }
            [held, absent.node]
          end
        end

        # The byte beside a value of +kind+ that may be nil: the kind's own where +present+ is a
        # mask of every bit, and NIL where it is one of none. NIL is one more than NUMBER, so a
        # number's is NUMBER and +absent+.
        private_class_method def self.value_tag(kind, absent, present)
          build = IR::Build
          return build.binop(:+, absent, build.int(NUMBER)) if kind == :number

          build.binop(:+, build.binop(:&, present, build.int(TAG_BESIDE_NIL.fetch(kind) - NIL)), build.int(NIL))
        end

        # What +value+ may hold beside nil, as .new takes it.
        private_class_method def self.kinds_held(value)
          case kind_beside_nil(value)
          when :words then { words: value.strings.compact.freeze, source: value.source, slots: value.slots }
          when :state then { symbol: true }
          when :fraction then { fraction: true }
          else {}
          end
        end

        # The kind +value+ is where it is not nil, or nil where .of_or_nil does not take +value+.
        def self.kind_beside_nil(value)
          return (:words if value.strings.include?(nil)) if value.is_a?(Words)
          return unless value.is_a?(OrNil) && TAG_BESIDE_NIL.key?(value.kind)

          value.kind unless value.kind == :fraction && value.handle.fraction_bits != DSL::Fraction::DEFAULT_BITS
        end

        # Is +value+ one that .of_or_nil takes?
        def self.beside_nil?(value) = !kind_beside_nil(value).nil?

        # The same place, where it is known not to hold what +without+ names (:nil, :words, :symbol
        # or :fraction): the others it may hold stay.
        private def known_not(without)
          Mixed.new(@builder, @handle, @tag, nilable: @nilable && without != :nil, words: without == :words ? nil : @words,
                                             source: @source, symbol: @symbol && without != :symbol,
                                             fraction: @fraction && without != :fraction, slots: @slots)
        end

        # The numbers kept beside the String's number where the place holds words with numbers in
        # them (a Kinds::Template): the variables or reads of them, in order.
        attr_reader :slots

        # The same value, its number and its byte read from +handle+ and +tag+ in place of its own.
        def moved(handle, tag)
          Mixed.new(@builder, handle, tag, nilable: @nilable, words: @words, source: @source, symbol: @symbol, fraction: @fraction, slots: @slots)
        end

        # May the place hold a fraction? Its slot holds the raw fixed-point number then.
        def fraction? = @fraction

        # The same place read where it is known not to hold a fraction.
        def without_fraction = known_not(:fraction)

        # A test of whether the place holds a fraction now.
        def fraction_test = tag_test(FRACTION)

        # The fraction it holds, where it holds one: its slot read at the fraction's scale.
        def fraction = DSL::Value.new(@builder, @handle.node, fraction_bits: DSL::Fraction::DEFAULT_BITS)

        # May the place hold a Symbol?
        def symbol? = @symbol

        # The same place read where it is known not to hold a Symbol.
        def without_symbol = known_not(:symbol)

        # A test of whether the place holds a Symbol now.
        def symbol_test = tag_test(SYMBOL)

        # The Symbol it holds, where it holds one: a state, which a name is compared with by number.
        def symbol_read = State.new(handle: DSL::Value.new(@builder, @handle.node).tap(&:discard!))

        def nilable? = @nilable

        # May the place hold a String?
        def words? = !@words.nil?

        # The same place read where it is known not to be nil.
        def without_nil = known_not(:nil)

        # The same place read where it is known not to hold a String.
        def without_words = known_not(:words)

        # A test of whether the place holds a String now.
        def words_test = tag_test(WORDS)

        # The String it holds, where it holds one: one of several known (Kinds::Words).
        def words_read
          Words.new(handle: DSL::Value.new(@builder, @handle.node).tap(&:discard!), strings: @words.dup.freeze, source: @source, slots: @slots)
        end

        # A test of whether the place holds nil now.
        def nil_test = tag_test(NIL)

        # A test of whether the place holds true or false now.
        def flag_test = tag_test(FLAG)

        # A test of whether the place holds a whole number now.
        def number_test = tag_test(NUMBER)

        # The number it holds, where it holds one. Read from the variable's node, not as the
        # variable: one that was first given true or false is a flag to every test the walk makes of
        # a variable's name, and a number beside true is false of it.
        def number = DSL::Value.new(@builder, @handle.node)

        # The true or false it holds, where it holds one.
        def flag = DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))

        # `kind === value` for +kind+, a class of Ruby's: a test of the byte, and of the flag where
        # `true` and `false` differ in it, or true or false where every kind the place may hold
        # answers alike.
        def class_test(kind)
          tags = { Integer => NUMBER, String => (WORDS if words?), Symbol => (SYMBOL if symbol?), Float => (FRACTION if fraction?),
                   NilClass => (NIL if nilable?) }.compact
          of_kind = tags.select { |each, _| each <= kind }.values
          flags = [TrueClass, FalseClass].map { |each| each <= kind || false }
          return true if flags.all? && of_kind.size == tags.size
          return false if flags.none? && of_kind.empty?

          asked = of_kind.map { |tag| tag_test(tag) }
          asked << flag_class_test(*flags) if flags.any?
          asked.reduce { |one, other| one | other }
        end

        # A test of whether the byte is +tag+ now.
        private def tag_test(tag) = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(tag)))

        # A test of whether the place holds true, false, or either, as +of_true+ and +of_false+ ask.
        private def flag_class_test(of_true, of_false)
          return flag_test if of_true && of_false

          flag_test & DSL::Condition.new(@builder, IR::Build.binop(of_true ? :!= : :==, @handle.node, IR::Build.int(0)))
        end

        # Ruby's truth of it: a number or String is always true, so only a flag may be false.
        def truth
          answer = number_test | flag
          answer |= words_test if words?
          answer |= symbol_test if symbol?
          answer |= fraction_test if fraction?
          answer
        end

        # The nodes of the IR that reading it reads.
        def nodes = [@handle.node, @tag.node]
      end
    end
  end
end
