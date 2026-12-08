# frozen_string_literal: true

require "rubocop"

# Must stay defined once: a worktree lies inside the main checkout, so RuboCop reads both
# checkouts' .rubocop.yml and loads this file from each.
return if defined?(RuboCop::Cop::VBlank::FlagsWrittenAsNumbers)

module RuboCop
  module Cop
    module VBlank
      # An Array of flags written as 0 and 1. The plain Ruby compiler keeps an Array of `true` and `false`
      # a byte an item, so the numbers are a stand-in for what it builds:
      #
      #   taken = Array.new(3, 0)                taken = Array.new(3, false)
      #   taken[g] = 1                    =>     taken[g] = true
      #   if taken[g] == 0                       if !taken[g]
      #
      # Two shapes are flagged: an `Array.new(count, 0)` whose items are only ever set to 0 or 1 and only
      # compared with `== 0`, `== 1` or `!=` (the Array names nothing else it is used for), and a test
      # written as `test ? 1 : 0` into an Array item.
      #
      # The pre-commit hook runs this cop on the Ruby files being committed (.githooks/pre-commit). An
      # Array that holds the original's own bytes, or a data pack's, is not a flag Array: it turns the
      # cop off on that line with the reason.
      class FlagsWrittenAsNumbers < Base
        ARRAY_MSG = "This Array only holds 0 and 1, and the game compares each item with 0 or 1. Make it an " \
                    "Array of `false` and `true`, and write and test the items as they are."
        TERNARY_MSG = "This test is written as 1 or 0 into an Array. Write the test itself into the Array " \
                      "(`flags[i] = test`) and read the item as it is."

        def on_send(node)
          if node.method?(:new) && node.receiver&.const_type? && node.receiver.short_name == :Array
            flag_array(node)
          elsif node.method?(:[]=) && (value = node.last_argument) && one_or_zero_test?(value)
            add_offense(value, message: TERNARY_MSG)
          end
        end
        alias on_csend on_send

        private

        # `name = Array.new(count, 0)` whose every use in the file is a 0 or 1 written, or a comparison with 0 or 1.
        def flag_array(node)
          return unless node.arguments.size >= 2 && node.arguments[1].int_type? && node.arguments[1].value.zero?

          holder = node.parent
          return unless holder&.lvasgn_type? || holder&.ivasgn_type?

          uses = uses_of(holder)
          return unless uses.any? && uses.all? { |use| flag_use?(use) }
          return unless uses.any? { |use| written?(use) } && uses.any? { |use| compared?(use) }

          add_offense(node, message: ARRAY_MSG)
        end

        # The nodes that read the name +holder+ assigns, other than the assignment itself.
        def uses_of(holder)
          kind = holder.lvasgn_type? ? :lvar : :ivar
          processed_source.ast.each_node(kind).select { |use| use.children.first == holder.name }
        end

        def flag_use?(use) = written?(use) || compared?(use) || sized?(use)

        # `name[at] = 0` or `= 1`, or a test as 1 or 0.
        def written?(use)
          parent = use.parent
          parent&.send_type? && parent.method?(:[]=) && parent.receiver.equal?(use) && flag_number?(parent.last_argument)
        end

        # `name[at] == 0`, `== 1` or `!=` with either.
        def compared?(use)
          read = use.parent
          return false unless read&.send_type? && read.method?(:[]) && read.receiver.equal?(use)

          test = read.parent
          test&.send_type? && %i[== !=].include?(test.method_name) && test.receiver.equal?(read) && test.first_argument&.int_type? && [0, 1].include?(test.first_argument.value)
        end

        def sized?(use)
          parent = use.parent
          parent&.send_type? && %i[size length].include?(parent.method_name) && parent.receiver.equal?(use)
        end

        def flag_number?(node) = (node.int_type? && [0, 1].include?(node.value)) || one_or_zero_test?(node)

        # `test ? 1 : 0` or `test ? 0 : 1`.
        def one_or_zero_test?(node)
          node.if_type? && node.ternary? && node.if_branch&.int_type? && node.else_branch&.int_type? &&
            [node.if_branch.value, node.else_branch.value].sort == [0, 1]
        end
      end
    end
  end
end
