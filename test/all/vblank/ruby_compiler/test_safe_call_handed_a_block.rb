# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `list&.all?(&:none?)` hands the method a block made of a name, as `list.all?(&:none?)` does,
# and is held to Ruby's answer.
class TestSafeCallHandedABlock < Minitest::Test
  include RubyAnswers

  STEPS = [[], []].freeze
  MORE = [[], [1]].freeze

  def test_a_name_handed_to_a_safe_call_on_a_known_array
    agrees("safe call with a name", reads: %i[a b], passes: 4, on: COMPILER) do
      a = b = 0
      game_loop do
        a = 1 if STEPS&.all?(&:empty?)
        b = 1 if MORE&.all?(&:empty?)
      end
    end
  end
end
