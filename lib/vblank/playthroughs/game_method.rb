# frozen_string_literal: true

require "prism"

module VBlank
  module Playthroughs
    # What a method of a game's own class does, as far as a test that reads a copy of an object
    # asks: a plain reader gives its field, and any other method is game code that the copy cannot
    # run. It is told from the method's own source, so that no method of the game is run to find
    # out.
    module GameMethod
      # What every object has, which is no method of the game's.
      OBJECT_METHOD_OWNERS = [::BasicObject, ::Kernel, ::Object].freeze

      ATTRIBUTE_READERS = %i[attr attr_reader attr_accessor].freeze

      class << self
        # Does the game's class +klass+ have a method +name+ that does more than read `@name`?
        def computes?(klass, name) = !defined_by_game(klass, name).nil? && !reads_field?(klass, name)

        # Is the method +name+ of +klass+ `attr_reader`'s, or a `def` that only gives `@name`? A
      # `?` name's `@` variable is the name without the `?`, as in `def open? = @open`.
        def reads_field?(klass, name)
          method = defined_by_game(klass, name)
          return false unless method && method.arity.zero?

          file, line = method.source_location
          return false unless file && File.file?(file)

          reader_at?(Prism.parse_file(file).value, name, line)
        end

        private

        def defined_by_game(klass, name)
          return nil unless klass && (klass.method_defined?(name) || klass.private_method_defined?(name))

          method = klass.instance_method(name)
          method unless OBJECT_METHOD_OWNERS.include?(method.owner)
        end

        def reader_at?(tree, name, line)
          queue = [tree]
          until queue.empty?
            node = queue.shift
            location = node.location
            next unless line.between?(location.start_line, location.end_line)

            case node
            when Prism::DefNode then return only_reads?(node, name) if node.name == name && location.start_line == line
            when Prism::CallNode then return true if attribute_reader_of?(node, name)
            end
            queue.concat(node.compact_child_nodes)
          end
          false
        end

        def attribute_reader_of?(node, name)
          ATTRIBUTE_READERS.include?(node.name) && node.arguments &&
            node.arguments.arguments.any? { |each| each.is_a?(Prism::SymbolNode) && each.unescaped == name.to_s }
        end

        def only_reads?(definition, name)
          body = definition.body
          body = body.body.first if body.is_a?(Prism::StatementsNode) && body.body.size == 1
          body = body.arguments.arguments.first if body.is_a?(Prism::ReturnNode) && body.arguments&.arguments&.size == 1
          body.is_a?(Prism::InstanceVariableReadNode) && body.name == :"@#{name.to_s.chomp('?')}"
        end
      end
    end
  end
end
