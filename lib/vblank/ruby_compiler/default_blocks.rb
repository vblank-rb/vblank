# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a Hash made with a default block, `Hash.new { |h, k| h[k] = k * 2 }`, may hold for
    # per-frame code to read it (KnownHashes#default_block_read).
    #
    # The console cannot run such a block where a key is missing, but it can pick between the
    # item the Hash holds and what the block gives, where the block is a function of the key
    # alone. Then the store the block makes cannot be seen: the same key gives the same value
    # each time. A block is that function where it is one line, either `h[k] = expr` or `expr`,
    # whose `expr` reads no name but `k`: no other local, no instance or global variable, no
    # `self`, no call without a receiver, no block of its own, and no `h` apart from the store.
    # Its value must be a plain value: a number, true, false, nil or a Symbol (#plain_value?).
    #
    # Method: our own. A purity test of one line's syntax, kept narrow so that a store cannot be
    # seen.
    module DefaultBlocks
      # The operators whose answer on plain values is a plain value.
      OPERATORS = %i[+ - * / % ** & | ^ << >> == != < > <= >= <=> -@ +@ ! ~].freeze

      # The nodes that are a plain value alone: a number, true, false, nil or a Symbol.
      LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode,
                  Prism::NilNode, Prism::SymbolNode, Prism::ConstantReadNode].freeze

      # Is +block_node+, a Prism BlockNode, a function of its key alone?
      def self.function_of_key?(block_node)
        return false unless block_node.is_a?(Prism::BlockNode)

        names = parameter_names(block_node)
        return false unless names

        lines = block_node.body.is_a?(Prism::StatementsNode) ? block_node.body.body : []
        return false unless lines.one?

        hash_name, key_name = names
        value = stored_value(lines.first, hash_name, key_name) || lines.first
        plain_value?(value, key_name)
      end

      # The two names of +block_node+, `|h, k|`, or nil for any other parameters.
      def self.parameter_names(block_node)
        written = block_node.parameters
        return nil unless written.is_a?(Prism::BlockParametersNode) && written.parameters
        return nil unless written.locals.empty?

        taken = written.parameters
        required = taken.requireds
        return nil unless required.size == 2 && required.all?(Prism::RequiredParameterNode)
        return nil unless [taken.optionals, taken.posts, taken.keywords].all?(&:empty?)
        return nil if taken.rest || taken.keyword_rest || taken.block

        required.map(&:name)
      end

      # The `expr` of a line `h[k] = expr`, or nil where +line+ is not that.
      def self.stored_value(line, hash_name, key_name)
        return nil unless line.is_a?(Prism::CallNode) && line.name == :[]=
        return nil unless line.arguments&.arguments&.size == 2

        receiver = line.receiver
        key, value = line.arguments.arguments
        return nil unless local_named?(receiver, hash_name) && local_named?(key, key_name)

        value
      end

      def self.local_named?(node, name)
        node.is_a?(Prism::LocalVariableReadNode) && node.name == name && node.depth.zero?
      end

      # Is +node+ a plain value worked out from +key_name+ alone: literals, the key, and
      # operators, tests, `&&` and `||` of those? A block that gives an object (`Point.new`, an
      # Array, a String, any call not listed) is refused: Ruby stores one object and hands the
      # same one back, which the build cannot do for an object with an identity.
      def self.plain_value?(node, key_name)
        case node
        when *LITERALS then true
        when Prism::LocalVariableReadNode then local_named?(node, key_name)
        when Prism::ParenthesesNode, Prism::StatementsNode
          node.compact_child_nodes.all? { |child| plain_value?(child, key_name) }
        when Prism::AndNode, Prism::OrNode
          plain_value?(node.left, key_name) && plain_value?(node.right, key_name)
        when Prism::IfNode
          [node.predicate, node.statements, node.subsequent].compact.all? do |child|
            plain_value?(child, key_name)
          end
        when Prism::ElseNode then plain_value?(node.statements, key_name)
        when Prism::CallNode then plain_call?(node, key_name)
        else false
        end
      end

      def self.plain_call?(node, key_name)
        return false unless OPERATORS.include?(node.name) && node.receiver && node.block.nil?

        [node.receiver, *node.arguments&.arguments].all? { |child| plain_value?(child, key_name) }
      end
    end
  end
end
