# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # A row for every kind of node the loaded Prism can parse a game into, saying what the compiler
    # does with it in per-frame code and in setup. Setup runs as real Ruby, so there every kind is
    # `:ruby`. In per-frame code a kind is `:compiled`, or `:refused` with the one compiler error.
    #
    # The rows are for the classes of the Prism that is loaded (`Prism::Node.subclasses`), since
    # they are what parses the game. A newer Prism with a kind nobody decided has no row, and the
    # node-table test fails on it until somebody gives it one.
    #
    # A `:compiled` row is a promise of the design (docs/plain-ruby-compiler/prism-nodes.md), not a
    # claim that the walk builds it today: a kind the walk has not learned yet stops with
    # Refused.not_built_yet, naming it.
    module NodeTable
      # What the compiler does with one kind of node. +refusal+ is the Refusal for a `:refused` row.
      Row = Data.define(:per_frame, :setup, :refusal)

      # What a refused kind's error says: +what+ it is, +why+ the console cannot run it, and the
      # +fix+. See Refused.at.
      Refusal = Data.define(:what, :why, :fix)

      CHANGES_A_CLASS = "This changes the game's classes while the game plays, and they are fixed when the game is built."

      # The kinds per-frame code cannot hold, each with its refusal. Every other kind is compiled.
      REFUSED = {
        XStringNode: Refusal.new("A command in backticks", "The console has no other programs to run.",
                                 "To fix this, run the command above the game block and keep the result in a constant."),
        InterpolatedXStringNode: Refusal.new("A command in backticks", "The console has no other programs to run.",
                                             "To fix this, run the command above the game block and keep the result " \
                                             "in a constant."),
        PreExecutionNode: Refusal.new("`BEGIN`", "Nothing runs on the console before the game starts.",
                                      "To fix this, put the code above the game block."),
        PostExecutionNode: Refusal.new("`END`", "Nothing runs on the console after the game stops.",
                                       "To fix this, put the code above the game block."),
        FlipFlopNode: Refusal.new("A flip-flop", "It keeps a hidden yes or no, and the console has no place for it.",
                                  "To fix this, keep a flag of your own, like `on = true`, and test it."),
        MatchLastLineNode: Refusal.new("A Regexp alone as a test", "It reads the last line Ruby read from a file, " \
                                                                   "and the console has no files.",
                                       "To fix this, name the text to match, like `name.match?(/x/)`."),
        InterpolatedMatchLastLineNode: Refusal.new("A Regexp alone as a test", "It reads the last line Ruby read from " \
                                                                               "a file, and the console has no files.",
                                                   "To fix this, name the text to match, like `name.match?(/x/)`."),
        UndefNode: Refusal.new("`undef`", CHANGES_A_CLASS, "To fix this, do this above the game block."),
        AliasMethodNode: Refusal.new("`alias`", CHANGES_A_CLASS, "To fix this, do this above the game block."),
        AliasGlobalVariableNode: Refusal.new("`alias`", CHANGES_A_CLASS, "To fix this, do this above the game block."),
        ClassNode: Refusal.new("`class`", CHANGES_A_CLASS, "To fix this, write the class above the game block."),
        ModuleNode: Refusal.new("`module`", CHANGES_A_CLASS, "To fix this, write the module above the game block."),
        SingletonClassNode: Refusal.new("`class << self`", CHANGES_A_CLASS,
                                        "To fix this, write it above the game block."),
        DefNode: Refusal.new("`def`", CHANGES_A_CLASS, "To fix this, write the method above the game block."),
        ImaginaryNode: Refusal.new("A complex number", "The console has no complex numbers.",
                                   "To fix this, keep its two parts as two numbers."),
        RationalNode: Refusal.new("A rational number", "The console has no rational numbers.",
                                  "To fix this, use a fraction, like `0.5`, or keep the top and the bottom as two numbers."),
        # Prism's stand-in for code it could not read (ErrorRecoveryNode from Prism 2, MissingNode
        # before it). Ruby stops on such a file before any game is built, so this is only met in a
        # file that changed after it was loaded.
        ErrorRecoveryNode: Refusal.new("This line", "Ruby cannot read it.", "To fix this, correct the line."),
        MissingNode: Refusal.new("This line", "Ruby cannot read it.", "To fix this, correct the line.")
      }.freeze

      # The kinds per-frame code compiles, each written out, so a kind a newer Prism adds is in
      # neither list until somebody decides.
      COMPILED = %i[
        AlternationPatternNode AndNode ArgumentsNode ArrayNode ArrayPatternNode AssocNode AssocSplatNode
        BackReferenceReadNode BeginNode BlockArgumentNode BlockLocalVariableNode BlockNode BlockParameterNode
        BlockParametersNode BreakNode CallAndWriteNode CallNode CallOperatorWriteNode CallOrWriteNode CallTargetNode
        CapturePatternNode CaseMatchNode CaseNode ClassVariableAndWriteNode ClassVariableOperatorWriteNode
        ClassVariableOrWriteNode ClassVariableReadNode ClassVariableTargetNode ClassVariableWriteNode
        ConstantAndWriteNode ConstantOperatorWriteNode ConstantOrWriteNode ConstantPathAndWriteNode ConstantPathNode
        ConstantPathOperatorWriteNode ConstantPathOrWriteNode ConstantPathTargetNode ConstantPathWriteNode
        ConstantReadNode ConstantTargetNode ConstantWriteNode DefinedNode ElseNode EmbeddedStatementsNode
        EmbeddedVariableNode EnsureNode FalseNode FindPatternNode FloatNode ForNode ForwardingArgumentsNode
        ForwardingParameterNode ForwardingSuperNode GlobalVariableAndWriteNode GlobalVariableOperatorWriteNode
        GlobalVariableOrWriteNode GlobalVariableReadNode GlobalVariableTargetNode GlobalVariableWriteNode HashNode
        HashPatternNode IfNode ImplicitNode ImplicitRestNode InNode IndexAndWriteNode IndexOperatorWriteNode
        IndexOrWriteNode IndexTargetNode InstanceVariableAndWriteNode InstanceVariableOperatorWriteNode
        InstanceVariableOrWriteNode InstanceVariableReadNode InstanceVariableTargetNode InstanceVariableWriteNode
        IntegerNode InterpolatedRegularExpressionNode InterpolatedStringNode InterpolatedSymbolNode
        ItLocalVariableReadNode ItParametersNode KeywordHashNode KeywordRestParameterNode LambdaNode
        LocalVariableAndWriteNode LocalVariableOperatorWriteNode LocalVariableOrWriteNode LocalVariableReadNode
        LocalVariableTargetNode LocalVariableWriteNode MatchPredicateNode MatchRequiredNode MatchWriteNode
        MultiTargetNode MultiWriteNode NextNode NilNode NoBlockParameterNode NoKeywordsParameterNode
        NumberedParametersNode NumberedReferenceReadNode OptionalKeywordParameterNode OptionalParameterNode OrNode
        ParametersNode ParenthesesNode PinnedExpressionNode PinnedVariableNode ProgramNode RangeNode RedoNode
        RegularExpressionNode RequiredKeywordParameterNode RequiredParameterNode RescueModifierNode RescueNode
        RestParameterNode RetryNode ReturnNode SelfNode ShareableConstantNode SourceEncodingNode SourceFileNode
        SourceLineNode SplatNode StatementsNode StringNode SuperNode SymbolNode TrueNode UnlessNode UntilNode
        WhenNode WhileNode YieldNode
      ].freeze

      # Kinds written above that the loaded Prism may lack, since another Prism VBlank runs on has
      # them. A game's bundle resolves its own Prism, so both lines of Prism are decided: Prism 2
      # added NoBlockParameterNode (`&nil`) and renamed MissingNode to ErrorRecoveryNode.
      KINDS_OF_OTHER_PRISMS = %i[NoBlockParameterNode ErrorRecoveryNode MissingNode].freeze

      # Every row, for the kinds the loaded Prism has. A kind written here that an older Prism
      # lacks has no class to key by, and is left out.
      ROWS = [*COMPILED.map { |name| [name, nil] }, *REFUSED].filter_map do |name, refusal|
        next unless Prism.const_defined?(name, false)

        [Prism.const_get(name, false), Row.new(per_frame: refusal ? :refused : :compiled, setup: :ruby, refusal: refusal)]
      end.to_h.then { |rows| Ractor.make_shareable(rows) }

      module_function

      # The row for +kind+, a subclass of Prism::Node, or nil for one with no row.
      def row(kind) = ROWS[kind]

      # The classes of +kinds+ that have no row.
      def classes_without_row(kinds = Prism::Node.subclasses) = kinds.reject { |kind| ROWS.key?(kind) }

      # The names written in the table that the loaded Prism has no class for: a misspelling, or a
      # kind Prism no longer has, unless it is one an older Prism has and this one dropped.
      def names_without_class
        (COMPILED + REFUSED.keys).reject { |name| Prism.const_defined?(name, false) } - KINDS_OF_OTHER_PRISMS
      end
    end
  end
end
