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

        # May the place hold a fraction? Its slot holds the raw fixed-point number then.
        def fraction? = @fraction

        # The same place read where it is known not to hold a fraction.
        def without_fraction = known_not(:fraction)

        # A test of whether the place holds a fraction now.
        def fraction_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(FRACTION)))

        # The fraction it holds, where it holds one: its slot read at the fraction's scale.
        def fraction = DSL::Value.new(@builder, @handle.node, fraction_bits: DSL::Fraction::DEFAULT_BITS)

        # May the place hold a Symbol?
        def symbol? = @symbol

        # The same place read where it is known not to hold a Symbol.
        def without_symbol = known_not(:symbol)

        # A test of whether the place holds a Symbol now.
        def symbol_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(SYMBOL)))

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
        def words_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(WORDS)))

        # The String it holds, where it holds one: one of several known (Kinds::Words).
        def words_read
          Words.new(handle: DSL::Value.new(@builder, @handle.node).tap(&:discard!), strings: @words.dup.freeze, source: @source, slots: @slots)
        end

        # A test of whether the place holds nil now.
        def nil_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(NIL)))

        # A test of whether the place holds true or false now.
        def flag_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(FLAG)))

        # A test of whether the place holds a whole number now.
        def number_test = DSL::Condition.new(@builder, IR::Build.binop(:==, @tag.node, IR::Build.int(NUMBER)))

        # The number it holds, where it holds one. Read from the variable's node, not as the
        # variable: one that was first given true or false is a flag to every test the walk makes of
        # a variable's name, and a number beside true is false of it.
        def number = DSL::Value.new(@builder, @handle.node)

        # The true or false it holds, where it holds one.
        def flag = DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))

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
