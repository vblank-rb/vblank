# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array's item read at a place that may be past the end, only to be compared with a number the game holds in a variable.
# Ruby's nil is equal to no number, so the compiler keeps no flag for nil (`:item_against_variable`); the answer must stay
# what Ruby's is where the place is past the end, or negative.
class TestItemAgainstVariable < Minitest::Test
  include RubyAnswers

  def test_an_item_past_the_end_is_equal_to_no_number
    agrees("ys[i] == fy", reads: %i[a hits], passes: 40, on: COMPILER) do
      xs = Array.new(capacity: 12)
      ys = Array.new(capacity: 12)
      a = 0
      hits = 0
      fy = 0
      game_loop do
        a += 1
        xs.push a % 5 if xs.size < 12
        ys.push a % 3 if ys.size < 6
        fy = a % 4
        repeat(xs.length) do |i|
          hits += 1 if ys[i] == fy
          hits += 100 if ys[i] != fy
        end
      end
    end
  end

  def test_a_place_below_zero_counts_from_the_end
    agrees("ys[k] == fy", reads: %i[a hits], passes: 40, on: COMPILER) do
      ys = [1, 2, 3]
      a = 0
      hits = 0
      fy = 0
      game_loop do
        a += 1
        k = (a % 9) - 5
        fy = a % 4
        hits += 1 if ys[k] == fy
        hits += 100 if ys[k] != fy
      end
    end
  end
end
