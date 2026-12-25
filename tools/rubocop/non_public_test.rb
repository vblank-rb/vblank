# frozen_string_literal: true

require "rubocop"

# Must stay defined once: a worktree lies inside the main checkout, so RuboCop reads both
# checkouts' .rubocop.yml and loads this file from each.
return if defined?(RuboCop::Cop::VBlank::NonPublicTest)

module RuboCop
  module Cop
    module VBlank
      # A test method that is private or protected. Minitest runs only the public methods whose
      # names start with `test_`, so such a test never runs, and nothing says so.
      #
      #   private                      def test_the_clamp   # runs
      #                           =>   end
      #   def test_the_clamp
      #   end                          private
      #
      # Each class and module is read by itself, top to bottom: a bare `private`, `protected` or
      # `public`, the same word in front of a `def`, and the same word given the method's name.
      # A method that takes arguments is a helper, since minitest passes a test none. A block is not
      # one of them.
      #
      # The pre-commit hook runs this cop on the test files being committed.
      class NonPublicTest < Base
        MSG = "Minitest never runs `%<name>s`, because it is %<visibility>s. Move it above `%<visibility>s`. " \
              "If it is a helper and not a test, give it a name that does not start with `test_`."

        VISIBILITY_CALLS = %i[public private protected].freeze

        # A test method as read so far: its `def`, and the visibility it has.
        FoundTest = Data.define(:definition, :visibility)

        def on_class(node)
          tests = {}
          read_visibility(node.body, :public, tests)
          tests.each { |name, found| flag_non_public(name, found) }
        end
        alias on_module on_class

        private

        def flag_non_public(name, found)
          return if found.visibility == :public

          add_offense(found.definition.loc.name, message: format(MSG, name: name, visibility: found.visibility))
        end

        # Reads one statement of a class body into +tests+, and returns the visibility that the
        # statements after it have.
        def read_visibility(node, visibility, tests)
          case node&.type
          when :begin, :kwbegin
            node.children.reduce(visibility) { |current, child| read_visibility(child, current, tests) }
          when :if
            [node.if_branch, node.else_branch].reduce(visibility) { |current, child| read_visibility(child, current, tests) }
          when :def
            record_test(node, visibility, tests)
            visibility
          when :send
            read_visibility_call(node, visibility, tests)
          else
            visibility
          end
        end

        def read_visibility_call(node, visibility, tests)
          return visibility unless node.receiver.nil? && VISIBILITY_CALLS.include?(node.method_name)
          return node.method_name if node.arguments.empty?

          node.arguments.each { |argument| set_visibility(argument, node.method_name, tests) }
          visibility
        end

        # One argument of `private`, `protected` or `public`: a `def`, a name, or a list of names.
        def set_visibility(argument, visibility, tests)
          case argument.type
          when :def then record_test(argument, visibility, tests)
          when :array then argument.children.each { |name| set_visibility(name, visibility, tests) }
          when :sym, :str
            name = argument.value.to_s
            tests[name] = tests[name].with(visibility: visibility) if tests.key?(name)
          end
        end

        def record_test(definition, visibility, tests)
          name = definition.method_name.to_s
          return unless name.start_with?("test_") && definition.arguments.all?(&:blockarg_type?)

          tests[name] = FoundTest.new(definition: definition, visibility: visibility)
        end
      end
    end
  end
end
