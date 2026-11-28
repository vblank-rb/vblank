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

      # The pure methods, by the class they are asked of.
      PURE = {
        Integer => [*NUMBER_OPERATORS, :&, :|, :^, :<<, :>>, :~, :even?, :odd?].freeze,
        Float => NUMBER_OPERATORS,
        Symbol => %i[== !=].freeze,
        String => %i[== != size].freeze,
        TrueClass => %i[== != & | ^].freeze,
        FalseClass => %i[== != & | ^].freeze,
        NilClass => %i[== != nil?].freeze
      }.freeze

      # The pure methods of an Array whose items are all numbers. Of any other Array they may call a
      # game's own `<=>`, which is per-frame code.
      ARRAY_OF_NUMBERS = %i[max min sum size length first last include?].freeze

      module_function

      # Is +name+ asked of +receiver+ a pure core method? `!` is, of every class here: a game's
      # object may have a `!` of its own, which is walked.
      def pure?(receiver, name)
        return receiver.all?(Numeric) && ARRAY_OF_NUMBERS.include?(name) if receiver.instance_of?(Array)

        kept = PURE[receiver.class] or return false

        name == :! || kept.include?(name)
      end
    end
  end
end
