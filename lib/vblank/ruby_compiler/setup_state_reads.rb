# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The reads of state that changes, which a scene's setup makes.
    #
    # Ruby runs a scene's `initialize` again at each `start_over`, and a read of a class variable,
    # a global or a variable of a class (`@count` in a `def self.`) can answer another value each
    # time. The built game ran that setup once, when it was built, so it keeps the first answer.
    # A game that uses `start_over` or `keep part:` is refused where its scenes' setup reads one.
    #
    # The scan reads the trees of `initialize` and of the methods it calls in the game's files: a
    # call with no receiver or `self`, a call on a class or module the game wrote (`Cache.count`,
    # whose methods are read too) and `Name.new`, whose `initialize` is read.
    #
    # Method: our own. The trees of `initialize` and what it calls are read, since Ruby runs it
    # again at `start_over` and the built game does not.
    class SetupStateReads
      # One read: its +name+, the +scene+ class whose setup makes it, and +place+ ("game.rb:12").
      Read = Data.define(:name, :scene, :place)

      # A line that reads a global or a class variable: `+=` and `||=` read before they write.
      # A plain write is not one. This check asks only what setup reads; a scene's making that
      # changes such a value, by any line, is refused by OutsideChanges.
      READ_NODES = [Prism::GlobalVariableReadNode, Prism::GlobalVariableOrWriteNode,
                    Prism::GlobalVariableAndWriteNode, Prism::GlobalVariableOperatorWriteNode,
                    Prism::ClassVariableReadNode, Prism::ClassVariableOrWriteNode,
                    Prism::ClassVariableAndWriteNode, Prism::ClassVariableOperatorWriteNode].freeze
      private_constant :READ_NODES

      CLASS_LEVEL_NODES = [Prism::InstanceVariableReadNode, Prism::InstanceVariableOrWriteNode,
                           Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode].freeze
      private_constant :CLASS_LEVEL_NODES

      # The reads made by the setup of each class in +scenes+.
      def self.in_setup_of(scenes)
        scenes.flat_map { |scene| new(scene).reads }.uniq
      end

      def initialize(scene)
        @scene = scene
        @visited = {}
        @reads = []
      end

      def reads
        scan(InitializeWatch.written_initialize(@scene), @scene)
        @reads
      end

      private

      def scan(method, receiver_kind)
        file, line = method.source_location
        return unless file && RubyCompiler.game_code_path?(file) && File.file?(file)
        return if @visited.key?([file, line, method.name]) || !Source.written_with_def?(method)

        @visited[[file, line, method.name]] = true
        found = Source.method_tree(method)
        singleton = method.owner.singleton_class?
        walk(found.node.body, found, singleton, receiver_kind, file)
      end

      def walk(node, found, singleton, receiver_kind, file)
        return unless node

        note_read(node, singleton, file) if read_of_changing_state?(node, singleton)
        follow_call(node, found, receiver_kind) if node.is_a?(Prism::CallNode)
        node.compact_child_nodes.each { |child| walk(child, found, singleton, receiver_kind, file) }
      end

      def read_of_changing_state?(node, singleton)
        return true if READ_NODES.any? { |kind| node.is_a?(kind) } && game_variable?(node)

        singleton && CLASS_LEVEL_NODES.any? { |kind| node.is_a?(kind) }
      end

      def game_variable?(node) = !node.name.to_s.start_with?("$") || HeldBy.game_global_name?(node.name)

      def note_read(node, _singleton, file)
        place = "#{File.basename(file)}:#{node.location.start_line}"
        @reads << Read.new(name: node.name.to_s, scene: @scene, place: place)
      end

      # Reads the method a call runs, where it is a method written in a file of the game.
      def follow_call(call, found, receiver_kind)
        target = call_target(call, found, receiver_kind)
        scan(*target) if target
      end

      def call_target(call, found, receiver_kind)
        receiver = call.receiver
        if receiver.nil? || receiver.is_a?(Prism::SelfNode)
          if receiver_kind.method_defined?(call.name) || receiver_kind.private_method_defined?(call.name)
            return [receiver_kind.instance_method(call.name), receiver_kind]
          end
        elsif receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
          kind = constant_named(receiver.full_name, found)
          return nil unless kind.is_a?(Module)
          return [InitializeWatch.written_initialize(kind), kind] if call.name == :new && kind.is_a?(Class)

          method = kind.method(call.name) if kind.respond_to?(call.name, true)
          return [method.unbind, method.owner] if method&.owner&.singleton_class?
        end
        nil
      end

      def constant_named(path, found)
        found.nesting.reverse_each do |owner|
          return owner.const_get(path) if owner.const_defined?(path)
        end
        Object.const_get(path)
      rescue NameError
        nil
      end
    end
  end
end
