# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array of numbers the game keeps (`Array.new(n) { var ... }`) is set item by item with `=`,
# as Ruby does for an Array, and read back.
class TestArrayOfNumbersSetWithEquals < Minitest::Test
  include RubyAnswers

  def test_an_item_set_with_equals_reads_back_what_was_set
    player = played_game(3, :compiled) do
      counts = Array.new(3) { |i| var(:"count_#{i}", i) }
      first = var(:first, 0)
      second = var(:second, 0)
      game_loop do
        counts[1] = counts[1] + 10
        counts[0] = 7
        first = counts[0]
        second = counts[1]
      end
    end

    assert_equal [7, 31], [player[:first], player[:second]]
  end

  def test_an_item_set_in_a_loop_over_the_places
    player = played_game(2, :compiled) do
      counts = Array.new(4) { |i| var(:"item_#{i}", 0) }
      total = var(:total, 0)
      game_loop do
        4.times { |i| counts[i] = (counts[i] + i) & 0xFF }
        total = counts[3]
      end
    end

    assert_equal 6, player[:total]
  end
end
