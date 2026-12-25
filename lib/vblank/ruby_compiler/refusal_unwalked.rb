# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # Whether code the walk never reached, because a refusal stopped it at a call, could change a
    # place the code of a printed fix reads (RefusalRewrite).
    #
    # The walk stops at a refused call. What comes after the call in the same line, the body of a
    # condition the call is in, the rest of a block that repeats, and the rest of a method that has
    # no line of its own to stop at, were never walked, so a write there was never seen. A fix that
    # is printed beside such a write can be wrong. This finds the first such place.
    #
    # Method: our own. A scan of what the walk did not reach, for a write that a printed fix would
    # miss (docs/research/ruby-compiler-prior-art.md, 11).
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
                    Prism::TrueNode, Prism::FalseNode, Prism::StringNode, Prism::CaseNode,
                    Prism::WhenNode].freeze

      # The first node after +call+, inside +scope+ (a Prism node), that could change a place the
      # game plays, or nil where none could. Only the answer of +call+ asked for in the same line
      # (`.length`), reads, and changes to locals are shown to change nothing. A node that
      # encloses +call+ and runs after it is judged too, so it can be the answer: a chained
      # `.select { ... }` comes after the call it is chained on.
      def self.first_change(scope, call, fix_reads: [])
        risky_nodes(scope, call, fix_reads: fix_reads).first
      end

      # Every node that could change a place the game plays: first the enclosing ones, then those
      # that run after (see #first_change). The scope itself where +call+ is not in it.
      def self.risky_nodes(scope, call, fix_reads: [])
        path = path_to(scope, call)
        return [scope] unless path

        after = nodes_after(scope, call, path)
        enclosing = path.each_cons(2).filter_map do |node, below|
          node unless safe_ancestor?(node, below, fix_reads)
        end
        enclosing + after.reject { |node| safe_after?(node, fix_reads) }
      end

      # Is +node+ a write to a field that the printed fix does not read (+fix_reads+)? What it
      # writes cannot change that fix's answer.
      def self.writes_other_field?(node, fix_reads)
        WRITE_NODES.include?(node.class) && !fix_reads.include?(node.name)
      end

      def self.safe_after?(node, fix_reads)
        SAFE_AFTER.include?(node.class) || writes_other_field?(node, fix_reads)
      end

      # Is +call+ in a place of +scope+ that always runs when its statement does? Not inside an
      # operand of `&&`, `||`, `?:`, `||=`, a condition or a branch, a `case`, a block or a loop,
      # which may run it not at all, or more than once: putting it on a line of its own there
      # would change what runs.
      def self.hoistable?(scope, call)
        path = path_to(scope, call) or return true
        statements = path.rindex { |node| node.is_a?(Prism::StatementsNode) } || 0
        path.drop(statements + 1).each_cons(2).none? do |node, below|
          NOT_ALWAYS_RUN.include?(node.class) || (node.is_a?(Prism::CallNode) && node.safe_navigation? &&
                                                  node.receiver.equal?(below) == false)
        end
      end

      # The nodes that run what is inside them not at all, or a number of times.
      NOT_ALWAYS_RUN = [Prism::AndNode, Prism::OrNode, Prism::IfNode, Prism::UnlessNode,
                        Prism::CaseNode, Prism::WhenNode, Prism::WhileNode, Prism::UntilNode,
                        Prism::BlockNode, Prism::LambdaNode, Prism::ForNode, Prism::RescueNode,
                        Prism::RescueModifierNode, Prism::InstanceVariableOrWriteNode,
                        Prism::InstanceVariableAndWriteNode, Prism::LocalVariableOrWriteNode,
                        Prism::LocalVariableAndWriteNode, Prism::ConstantOrWriteNode,
                        Prism::GlobalVariableOrWriteNode, Prism::ClassVariableOrWriteNode].freeze

      # The writes to one named field.
      WRITE_NODES = [Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode,
                     Prism::InstanceVariableAndWriteNode,
                     Prism::InstanceVariableOperatorWriteNode].freeze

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
        skipped = other_branches(path)
        RefusalRewrite.each_node(scope) do |node|
          next unless node.location.start_offset >= call_end && !path.include?(node)

          after << node unless skipped.any? { |branch| inside?(node, branch) }
        end
        path.each_cons(2) { |node, below| after.concat(nodes_after_condition(node, below)) }
        after
      end

      # The branches of the conditionals on +path+ that the call is not in: they do not run once
      # a branch with the call has been chosen.
      def self.other_branches(path)
        found = []
        path.each_cons(2) do |node, below|
          branches = case node
                     when Prism::IfNode
                       node.predicate.equal?(below) ? [] : [node.statements, node.subsequent].compact
                     when Prism::UnlessNode
                       node.predicate.equal?(below) ? [] : [node.statements, node.else_clause].compact
                     when Prism::CaseNode then [*node.conditions, node.else_clause].compact
                     else []
                     end
          found.concat(branches.reject { |branch| branch.equal?(below) })
        end
        found
      end

      def self.inside?(node, branch)
        branch.location.start_offset <= node.location.start_offset &&
          node.location.end_offset <= branch.location.end_offset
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
      def self.safe_ancestor?(node, below, fix_reads = [])
        case node
        when Prism::CallNode
          return true if node.block.equal?(below)

          chained_read?(node, below)
        else safe_after?(node, fix_reads)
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
