# frozen_string_literal: true

module VBlank
  module DSL
    # A test the game makes as it plays, asked by VBlank's own library files written as game code.
    # The line that uses it writes each side once, to record the two arms of one branch:
    # open_yes_side, the code, close_side(nil), then open_no_side, the code, close_side(nil).
    class GameTest # :nodoc:
      # Is +value+ a test the game makes as it plays (a press, a flag it keeps), not one Ruby holds?
      def self.game_test?(value)
        value.is_a?(Condition) || (value.is_a?(Value) && (value.boolean? || !value.truth.nil?))
      end

      # +value+ as a Condition the game can branch on.
      def self.as_condition(value)
        return value unless value.is_a?(Value)

        value.truth ? value.truth == Value::TRUTHY_HELD : value != 0
      end

      def initialize(condition)
        @condition = condition
      end

      def open_yes_side
        @if_node = @condition.open_branch
        true
      end

      def open_no_side
        @condition.open_other_branch(@if_node)
        true
      end

      def close_side(_value) = @condition.close_branch
    end
  end
end
