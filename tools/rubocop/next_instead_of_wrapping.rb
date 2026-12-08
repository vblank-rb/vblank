# frozen_string_literal: true

require "rubocop"

# Must stay defined once: a worktree lies inside the main checkout, so RuboCop reads both
# checkouts' .rubocop.yml and loads this file from each.
return if defined?(RuboCop::Cop::VBlank::NextInsteadOfWrapping)

module RuboCop
  module Cop
    module VBlank
      # A block given to a game verb (`repeat`, `every`, `after`, `times`, `each` and the other walks,
      # `func`) that hand-writes what Ruby's `next` says: the whole block wrapped in one `if` or
      # `unless`, or its lines guarded by a flag that the block sets itself.
      #
      # The plain Ruby compiler builds `next` in these blocks, so the fix is to write it:
      #
      #   bricks.each do |brick|          bricks.each do |brick|
      #     if alive[brick] == 1     =>     next unless alive[brick] == 1
      #       ...                           ...
      #     end                          end
      #   end
      #
      # A short `if` that holds a few flat lines reads the same either way and is left alone. What is
      # flagged is a block whose one `if` holds more than four lines, or holds another test or a block
      # of its own, and a test on a flag that the block sets (the stand-in for a `break` or a `next`).
      #
      # The pre-commit hook runs this cop on the Ruby files being committed (.githooks/pre-commit).
      # A port that copies its original's layout on purpose turns it off on that line, with the reason.
      class NextInsteadOfWrapping < Base
        WRAPPED_MSG = "This block is one `%<word>s` around all its lines. Write `next %<opposite>s <test>` " \
                      "first, and the lines after it. Ruby ends the round at `next`, and the compiler builds it."
        FLAG_MSG = "This block skips its lines with the flag `%<flag>s`, which the block sets itself. " \
                   "Write `next` (or `break`) where the flag is set, and remove the flag."

        # The verbs whose block is one round of a walk, or one run of code.
        WALKS = %i[repeat every after times each each_with_index each_index reverse_each upto downto step each_char].freeze

        LONGEST_FLAT_BODY_LINES = 4

        def on_block(node)
          return unless verb_block?(node) && node.body

          lines = node.body.begin_type? ? node.body.children : [node.body]
          flag_on_wrapped_block(node) if lines.one?
          flags_set_inside(node).each { |name| flag_tests(lines, name) }
        end
        alias on_numblock on_block

        private

        def verb_block?(node)
          call = node.send_node
          WALKS.include?(call.method_name) || (call.method_name == :func && call.receiver.nil?)
        end

        # The block's one line is an `if` or `unless` with no other side, holding a lot.
        def flag_on_wrapped_block(node)
          body = node.body
          return unless body.if_type? && !body.modifier_form? && !body.ternary? && !body.elsif?

          held = guarded_side(body)
          return unless held && heavy?(held)

          add_offense(body.loc.keyword, message: format(WRAPPED_MSG, word: body.keyword, opposite: body.unless? ? "if" : "unless"))
        end

        # The side of +body+ that holds code, or nil where both do (an `else`).
        def guarded_side(body)
          # RuboCop reads an `unless`'s own lines as its if_branch, as it does an `if`'s.
          body.if_branch unless body.else_branch
        end

        def heavy?(held)
          held.line_count > LONGEST_FLAT_BODY_LINES || nested?(held)
        end

        def nested?(held)
          [held, *held.each_descendant].any? do |each|
            (each.if_type? && !each.ternary?) || each.block_type? || each.numblock_type? || each.case_type? || each.loop_keyword?
          end
        end

        # The locals the block assigns to, other than its own parameters.
        def flags_set_inside(node)
          parameters = node.arguments.each_descendant(:arg, :optarg, :restarg, :blockarg).map(&:name)
          node.body.each_node(:lvasgn).map { |each| each.children.first }.uniq - parameters
        end

        # A skip on exactly the flag +name+ among the block's own lines: `if name`, `unless name`, `if !name`, with
        # no other side. A flag that picks between two sides (a toggle) is a test, not a skip.
        def flag_tests(lines, name)
          lines.each do |line|
            next unless line.if_type? && !line.ternary? && !line.else? && flag_condition?(line.condition, name)

            add_offense(line.loc.keyword, message: format(FLAG_MSG, flag: name))
          end
        end

        def flag_condition?(condition, name)
          return true if condition.lvar_type? && condition.children.first == name

          condition.send_type? && condition.method?(:!) && condition.receiver&.lvar_type? && condition.receiver.children.first == name
        end
      end
    end
  end
end
