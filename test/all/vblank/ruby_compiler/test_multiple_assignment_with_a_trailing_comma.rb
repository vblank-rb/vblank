# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `first, = pair` takes the first of an Array and leaves the rest, as a library method does with
# the names an Array of variables holds (`angle_var, = affine_vars`). It is held to Ruby's answer.
class TestMultipleAssignmentWithATrailingComma < Minitest::Test
  include RubyAnswers

  PAIR = [4, 9].freeze

  def test_the_first_of_a_known_array
    agrees("first of a pair", reads: %i[a b], passes: 4, on: COMPILER) do
      a = b = 0
      game_loop do
        first, = PAIR
        a = first
        second, = [7, 8, 9]
        b = second
      end
    end
  end
end
