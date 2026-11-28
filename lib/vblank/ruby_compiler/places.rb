# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The places per-frame code writes, which live on the console as the game plays. Anything else
    # setup made stays Ruby, and per-frame code reads it as it is.
    #
    # A place is played because per-frame code writes it, never because of how a line is spelled.
    # So far the places are the locals of setup that a per-frame block writes, found in the block's
    # tree before it is walked, and each is a game variable named as the local is, starting from
    # the value setup left in it. The walk to a fixed point over every place per-frame code reaches
    # (instance variables, fields, captured locals keyed by their binding, each named by its path
    # from setup) takes this one's place as the compiler grows.
    class Places
      # The kinds of node that write a local.
      LOCAL_WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
                      Prism::LocalVariableAndWriteNode, Prism::LocalVariableOrWriteNode,
                      Prism::LocalVariableTargetNode].freeze

      # The kinds of node that open a scope of locals of their own inside a block.
      SCOPES = [Prism::BlockNode, Prism::LambdaNode].freeze

      def initialize(builder)
        @builder = builder
        @variables = {}
      end

      # The names of setup's locals that +block_node+, a per-frame block, writes.
      def self.setup_locals_written(block_node)
        found = []
        collect_setup_writes(block_node.body, 0, found) if block_node.body
        found.uniq
      end

      # Writes under +node+ of a local more than +level+ scopes out, which is outside the
      # per-frame block +level+ blocks up.
      def self.collect_setup_writes(node, level, found)
        found << node.name if LOCAL_WRITES.any? { |kind| node.is_a?(kind) } && node.depth > level
        inner = SCOPES.any? { |kind| node.is_a?(kind) } ? level + 1 : level
        node.compact_child_nodes.each { |child| collect_setup_writes(child, inner, found) }
      end
      private_class_method :collect_setup_writes

      # The game variable for setup's local +name+, made the first time it is asked for, starting
      # from +start+, the value setup left in the local. +place+ is the line asking.
      def variable(name, start, place:)
        @variables[name] ||= begin
          refuse_unknown_start!(name, start, place)
          @builder.var(name, start)
        end
      end

      def played?(name) = @variables.key?(name)

      private

      def refuse_unknown_start!(name, start, place)
        return if [Integer, Float, Symbol, TrueClass, FalseClass].any? { |kind| start.is_a?(kind) }

        raise Refused.not_built_yet(place, "`#{name}`, a local holding #{start.class} that the game changes,")
      end
    end
  end
end
