# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A line of the setting up that uses a field, or a block's own local, after the console has
    # written it. Ruby still holds the number from before, and only a local of the game block can
    # be handed its variable (SetupWrites), so the game block is read for such a line.
    module StaleReads
      # The verbs whose block the build walks and does not run: a use in one is of the variable.
      WALKED_BLOCK_VERBS = %i[game_loop func scene repeat every after once_a_frame each_pass on_timer].freeze

      # The first node of the game block +setup+ (Source::Found) that uses the place +key+ after
      # the line +line+, which writes it, or nil.
      def self.use_after(setup, key, line)
        scope = key.is_a?(Places::Key) ? block_at(setup.node, key.scope_start) : setup.node
        return unless scope

        run, walked = run_nodes(scope)
        # Where the walked blocks that start on the line end: what follows one there is after it.
        walked_end = walked.select { |call| call.location.start_line == line }.map { |call| call.location.end_offset }.max
        run.sort_by { |node| node.location.start_offset }.find do |node|
          location = node.location
          after = location.start_line > line || (location.start_line == line && walked_end && location.start_offset >= walked_end)
          after && uses?(node, key)
        end
      end

      # The block of the tree at +node+ that starts at +offset+, or nil: nil too for a walked one.
      def self.block_at(node, offset)
        waiting = [node]
        while (each = waiting.pop)
          return each if each.location.start_offset == offset && !each.is_a?(Prism::CallNode)

          next if walked_call?(each)

          waiting.concat(each.compact_child_nodes)
        end
        nil
      end

      # The nodes under +node+ that the setting up runs as Ruby, and the calls whose blocks it
      # walks.
      def self.run_nodes(node)
        run = []
        walked = []
        waiting = node.compact_child_nodes
        while (each = waiting.pop)
          run << each
          next waiting.concat(each.compact_child_nodes) unless walked_call?(each)

          walked << each
          waiting.concat(each.compact_child_nodes.reject { |child| child.is_a?(Prism::BlockNode) })
        end
        [run, walked]
      end

      def self.walked_call?(node)
        node.is_a?(Prism::CallNode) && node.receiver.nil? && !node.block.nil? && WALKED_BLOCK_VERBS.include?(node.name)
      end

      # Does +node+ read or write the place +key+?
      def self.uses?(node, key)
        case key
        when Places::Key then local_use?(node, key.name)
        else key.path == [:self] ? instance_variable_use?(node, key.name) : member_use?(node, key)
        end
      end

      def self.local_use?(node, name)
        case node
        when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          node.name == name
        else false
        end
      end

      def self.instance_variable_use?(node, name)
        case node
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableTargetNode
          node.name == name
        else false
        end
      end

      # A member of an object, or a slot of a Hash or an Array, named after whatever leads to it.
      def self.member_use?(node, key)
        root = key.path.find { |step| step != :self }
        member = key.name.respond_to?(:key) ? key.name.key : key.name
        case node
        when Prism::CallNode
          leads_from?(node.receiver, root) &&
            (node.name == member || node.name == :"#{member}=" || (%i[[] []= fetch].include?(node.name) && asks_for?(node, member)))
        when Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode
          leads_from?(node.receiver, root) && node.read_name == member
        when Prism::IndexOperatorWriteNode, Prism::IndexOrWriteNode, Prism::IndexAndWriteNode
          leads_from?(node.receiver, root) && asks_for?(node, member)
        else false
        end
      end

      # Does the expression +node+ start from the local or instance variable +root+?
      def self.leads_from?(node, root)
        case node
        when nil then false
        when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then node.name == root
        else leads_from?(node.compact_child_nodes.first, root)
        end
      end

      def self.asks_for?(node, member)
        case (asked = node.arguments&.arguments&.first)
        when Prism::SymbolNode then asked.unescaped.to_sym == member
        when Prism::StringNode then asked.unescaped == member
        when Prism::IntegerNode then asked.value == member
        else false
        end
      end
    end
  end
end
