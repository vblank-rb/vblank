# frozen_string_literal: true

module VBlank
  module RubyCompiler
    class StaleFields
      # The line that set or read a counted field (Field) where Ruby gave the build no word of it,
      # as `@x = 20` and `@y = @x` do. Asked only to write a refusal.
      #
      # Method: our own. The methods of the object and the lines of the game block are read.
      class Lines
        Line = Data.define(:path, :number)

        WRITES = [Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode, Prism::InstanceVariableTargetNode,
                  Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode].freeze
        READS = [Prism::InstanceVariableReadNode].freeze
        private_constant :WRITES, :READS

        # The classes a test tells a number of the game from its stand-in by.
        NUMBER_KINDS = %i[Integer Float].freeze
        # Calls that test each item against a class they are given.
        ITEM_TESTS = %i[grep grep_v all? any? none? one?].freeze
        private_constant :NUMBER_KINDS, :ITEM_TESTS

        # A method of the object's class, or the game block: its +file+ and the +nodes+ setup runs.
        Code = Data.define(:name, :file, :tree, :nodes)
        private_constant :Code

        def initialize(field, setup)
          @field = field
          @path, @line = Messages::AuthorSource.path_and_line(field.writer)
          @setup = Code.new(name: nil, file: setup.file, tree: setup.node, nodes: Lines.nodes_run(setup.node))
        end

        # The lines that can have set the field: one where the tree tells which, else each.
        def writes = lines(WRITES, :"#{@field.name.to_s.delete_prefix('@')}=")

        # The lines that can have frozen the object: a `freeze` on itself or on a name.
        def freezes
          [*own_methods, @setup].flat_map do |code|
            code.nodes.grep(Prism::CallNode).select { |node| node.name == :freeze && frozen_name?(node.receiver) }.map { |node| line_of(code, node) }
          end.uniq.first(1)
        end

        # Can a line test the class of the field with no question to the value, as `case @x` with
        # `when Integer`, `@x in Integer` and `Integer === @x` do? A local or a parameter so tested
        # may hold it.
        def kind_tested?
          [@setup, *own_methods].flat_map(&:nodes).any? { |node| kind_subjects(node).any? { |subject| may_hold_field?(subject) } }
        end

        # The lines that can have read it.
        def reads = lines(READS, @field.name.to_s.delete_prefix("@").to_sym)

        # The files that hold the game block and the methods of +object+.
        def self.files_of(object, setup)
          [setup.file, *methods_of(object).filter_map { |method| method.source_location&.first }].uniq
        end

        # The methods of the game's own classes that +object+ answers.
        def self.methods_of(object)
          owners = object.class.ancestors.take_while { |owner| !owner.equal?(Object) }
          owners.flat_map do |owner|
            (owner.instance_methods(false) + owner.private_instance_methods(false)).filter_map { |name| InitializeWatch.unwrapped(owner.instance_method(name)) }
          end
        end

        # +tree+ and every node under it.
        def self.nodes_under(tree)
          waiting = [tree]
          found = []
          while (node = waiting.shift)
            found << node
            waiting.concat(node.compact_child_nodes)
          end
          found
        end

        # The nodes under +node+ that setup runs: those of no block the console runs.
        def self.nodes_run(node)
          waiting = [node]
          run = []
          while (each = waiting.pop)
            run << each
            inner = each.compact_child_nodes
            inner = inner.reject { |child| child.is_a?(Prism::BlockNode) } if each.is_a?(Prism::CallNode) && StaleReads::WALKED_BLOCK_VERBS.include?(each.name)
            waiting.concat(inner)
          end
          run.sort_by { |each| each.location.start_offset }
        end

        private

        # What +node+ tests against a class of number.
        def kind_subjects(node)
          case node
          when Prism::CaseNode then node.conditions.flat_map(&:conditions).any? { |each| names_kind?(each) } ? [node.predicate].compact : []
          when Prism::CaseMatchNode then node.conditions.any? { |each| names_kind?(each.pattern) } ? [node.predicate].compact : []
          when Prism::MatchPredicateNode, Prism::MatchRequiredNode then names_kind?(node.pattern) ? [node.value] : []
          when Prism::CallNode then called_kind_subjects(node)
          else []
          end
        end

        def called_kind_subjects(call)
          given = call.arguments&.arguments || []
          return given if call.name == :=== && call.receiver && names_kind?(call.receiver)

          ITEM_TESTS.include?(call.name) && given.any? { |each| names_kind?(each) } ? [call.receiver].compact : []
        end

        def names_kind?(tree)
          Lines.nodes_under(tree).any? do |node|
            (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && NUMBER_KINDS.include?(node.name)
          end
        end

        def may_hold_field?(subject)
          accessor = @field.name.to_s.delete_prefix("@").to_sym
          Lines.nodes_under(subject).any? do |node|
            case node
            when Prism::LocalVariableReadNode then true
            when Prism::InstanceVariableReadNode then node.name == @field.name
            when Prism::CallNode then node.name == accessor && node.arguments.nil?
            else false
            end
          end
        end

        def frozen_name?(receiver)
          case receiver
          when nil, Prism::SelfNode, Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::CallNode then true
          else false
          end
        end

        def lines(kinds, accessor)
          around, others = own_methods.partition { |code| code.file == @path && spans?(code.tree, @line) }
          names = around.flat_map { |code| uses(code, kinds, accessor).map { |node| [code, node] } }
          after = names.find { |_, node| node.location.start_line > @line }
          return [line_of(*after)] if after

          asked = uses(@setup, kinds, accessor).select { |node| after_writer?(@setup, node) }.map { |node| [@setup, node] }
          called = [@setup, *own_methods].flat_map(&:nodes).grep(Prism::CallNode).to_set(&:name)
          run = others.select { |code| called.include?(code.name) }.flat_map { |code| uses(code, kinds, accessor).map { |node| [code, node] } }
          [asked, run, names].find(&:any?).to_a.map { |code, node| line_of(code, node) }.uniq
        end

        def line_of(code, node) = Line.new(path: code.file, number: node.location.start_line)

        def spans?(tree, line) = line.between?(tree.location.start_line, tree.location.end_line)

        # In the block that counts the field, only what follows the count. An object made there
        # counts it elsewhere.
        def after_writer?(code, node) = code.file != @path || !spans?(code.tree, @line) || node.location.start_line > @line

        def uses(code, kinds, accessor)
          code.nodes.select do |node|
            case node
            when *kinds then node.name == @field.name
            when Prism::CallNode, Prism::CallTargetNode then node.name == accessor && !node.receiver.nil?
            end
          end
        end

        # The object's own methods as read from their trees, the played ones of a scene left out.
        def own_methods
          @own_methods ||= Lines.methods_of(@field.object).filter_map { |method| code_of(method) }
        end

        def code_of(method)
          file, = method&.source_location
          # `<internal:array>` and the like are Ruby's own, with no file to read.
          return unless file && !file.start_with?("<") && RubyCompiler.game_code_path?(file) && Source.written_with_def?(method)
          return if method.name == :update && @field.object.is_a?(Scene)

          tree = Source.method_tree(method).node
          Code.new(name: method.name, file: file, tree: tree, nodes: Lines.nodes_run(tree))
        end
      end
    end
  end
end
