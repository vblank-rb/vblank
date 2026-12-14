# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array of whole numbers and true or false, with nil beside them, read at a place the game works
# out: each item keeps its own kind, held to Ruby's answer each pass.
class TestArrayOfNumbersAndFlagsReadAtAPlace < Minitest::Test
  include RubyAnswers

  def test_an_item_asked_for_its_truth
    agrees("xs[k % 4] as a test", reads: %i[seen], passes: 8, on: COMPILER) do
      xs = [1, nil, false, 4]
      k = 0
      seen = 0
      game_loop do
        seen += 1 if xs[k % 4]
        k += 1
      end
    end
  end

  def test_an_item_kept_in_a_name_and_told_from_false
    agrees("x = xs[k % 4]", reads: %i[truthy falsy], passes: 8, on: COMPILER) do
      xs = [0, true, false, 7]
      k = 0
      truthy = 0
      falsy = 0
      game_loop do
        x = xs[k % 4]
        truthy += 1 if x
        falsy += 1 if x == false
        k += 1
      end
    end
  end
end
