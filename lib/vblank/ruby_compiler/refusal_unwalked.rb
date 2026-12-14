# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Whether code the walk never reached, because a refusal stopped it at a call, could change a
    # place the code of a printed fix reads (RefusalRewrite).
    #
    # The walk stops at a refused call. What comes after the call in the same line, the body of a
    # condition the call is in, the rest of a block that repeats, and the rest of a method that has
    # no line of its own to stop at, were never walked, so a write there was never seen. A fix that
    # is printed beside such a write can be wrong. This finds the first such place.
    module RefusalUnwalked
      # The calls on a result that read it and change nothing, where no block is given.
      CHAINED_READS = %i[length size count empty? any? first last include? [] fetch dig to_a].freeze

      # The chained reads that answer a number or a flag, which an operator can then be applied to.
      COUNTING_READS = %i[length size count empty? any? include?].freeze

      # The operators on a number or a flag, which change nothing.
      OPERATORS = %i[+ - * / % == != < > <= >= !].freeze

      # The node classes of a conditional or loop, whose condition runs before the rest of it. The
      # rest may come before the condition in the source (`bump if kinds.any?`).
      CONDITIONALS = [Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode].freeze

      # Nodes that change nothing the game keeps, and whose children are judged on their own.
      SAFE_AFTER = [Prism::StatementsNode, Prism::ParenthesesNode, Prism::ArgumentsNode,
                    Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode,
                    Prism::LocalVariableTargetNode, Prism::LocalVariableOperatorWriteNode,
                    Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                    Prism::InstanceVariableReadNode, Prism::ConstantReadNode,
                    Prism::ConstantPathNode, Prism::SelfNode, Prism::ArrayNode,
                    Prism::KeywordHashNode, Prism::AssocNode, Prism::RangeNode, Prism::IfNode,
                    Prism::UnlessNode, Prism::ElseNode, Prism::WhileNode, Prism::UntilNode,
                    Prism::AndNode, Prism::OrNode, Prism::BlockNode, Prism::BlockParametersNode,
                    Prism::ParametersNode, Prism::RequiredParameterNode, Prism::DefNode,
                    Prism::BeginNode, Prism::ReturnNode, Prism::NextNode, Prism::BreakNode,
                    Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::NilNode,
                    Prism::TrueNode, Prism::FalseNode, Prism::StringNode].freeze

      # The first node after +call+, inside +scope+ (a Prism node), that could change a place the
      # game plays, or nil where none could. Only the answer of +call+ asked for in the same line
      # (`.length`), reads, and changes to locals are shown to change nothing. A node that
      # encloses +call+ and runs after it is judged too, so it can be the answer: a chained
      # `.select { ... }` comes after the call it is chained on.
      def self.first_change(scope, call)
        path = path_to(scope, call)
        return scope unless path

        after = nodes_after(scope, call, path)
        risky_ancestor = path.each_cons(2).find { |node, below| !safe_ancestor?(node, below) }
        risky_ancestor&.first || after.find { |node| !SAFE_AFTER.include?(node.class) }
      end

      # The statement of +scope+ that +call+ is in: the line of a block or method that holds it,
      # which the call can be put ahead of.
      def self.statement_of(scope, call)
        path = path_to(scope, call) or return scope
        statements = path.rindex { |node| node.is_a?(Prism::StatementsNode) }
        statements ? path[statements + 1] : scope
      end

      # The words for +node+, the node found by #first_change, as the code in the line reads.
      def self.text_of(node)
        text = node.slice.lines.first.strip
        return text unless node.is_a?(Prism::CallNode) && node.receiver

        "#{node.call_operator || '.'}#{node.name}#{' { ... }' if node.block}"
      end

      # The nodes of +scope+ that run after +call+: those that start after it ends, and the parts
      # of a conditional that run after a condition the call is in.
      def self.nodes_after(scope, call, path)
        call_end = call.location.end_offset
        after = []
        RefusalRewrite.each_node(scope) do |node|
          after << node if node.location.start_offset >= call_end && !path.include?(node)
        end
        path.each_cons(2) { |node, below| after.concat(nodes_after_condition(node, below)) }
        after
      end

      # The nodes from +scope+ down to +call+, which is the last, or nil where +call+ is not in it.
      # A node of another parse of the same file is the same node where it is at the same place,
      # and the last node is the one of +scope+'s own tree.
      def self.path_to(scope, call)
        return [scope] if same_node?(scope, call)
        return unless scope.location.start_offset <= call.location.start_offset &&
                      call.location.end_offset <= scope.location.end_offset

        scope.compact_child_nodes.each do |child|
          below = path_to(child, call)
          return [scope, *below] if below
        end
        nil
      end

      def self.same_node?(first, second)
        first.equal?(second) ||
          (first.class == second.class &&
           first.location.start_offset == second.location.start_offset &&
           first.location.end_offset == second.location.end_offset)
      end

      # The nodes of +node+, a conditional or loop that has +next_node+ as its condition, that run
      # after the condition.
      def self.nodes_after_condition(node, next_node)
        return [] unless CONDITIONALS.include?(node.class) && node.predicate.equal?(next_node)

        found = []
        node.compact_child_nodes.each do |child|
          RefusalRewrite.each_node(child) { |inner| found << inner } unless child.equal?(next_node)
        end
        found
      end

      # Does +node+, which has +below+ (its child on the way to the refused call) in it, change
      # nothing after the call is answered?
      def self.safe_ancestor?(node, below)
        case node
        when Prism::CallNode
          return true if node.block.equal?(below)

          chained_read?(node, below)
        else SAFE_AFTER.include?(node.class)
        end
      end

      # Is +node+ a call on +below+, the answer of the refused call or of a read chained on it, that
      # changes nothing? Only reads on a short list, and an operator on a number or a flag, are
      # shown to: any other call may be a method of a game object the helper gives back.
      def self.chained_read?(node, below)
        return false unless node.receiver.equal?(below) && node.block.nil?
        return true if CHAINED_READS.include?(node.name)

        OPERATORS.include?(node.name) && below.is_a?(Prism::CallNode) &&
          COUNTING_READS.include?(below.name)
      end
    end
  end
end
