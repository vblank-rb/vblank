# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The items of a Hash the game changes read whole: `values`, and `map` and `sum` given a block.
# Each answers as Ruby does as every pass ends.
class TestHashItemsReadWhole < Minitest::Test
  include RubyAnswers

  def test_values_of_a_hash_the_game_changes
    agrees("h.values.sum, kept values", reads: %i[a b c], passes: 4) do
      h = { x: 1, y: 2, z: 3 }
      a = b = c = 0
      game_loop do
        h[:x] += 1
        kept = h.values
        h[:y] += 10
        a = kept.sum
        b = h.values.sum
        c = h.values.max
      end
    end
  end

  def test_map_and_sum_given_a_block
    agrees("h.map, h.sum with a block", reads: %i[a b c], passes: 4) do
      h = { x: 1, y: 2 }
      a = b = c = 0
      game_loop do
        h[:x] += 1
        a = h.sum { |_key, value| value * 3 }
        b = h.map { |key, value| key == :x ? value : -value }.sum
        c = h.map { |_key, value| value + 1 }.max
      end
    end
  end
end
