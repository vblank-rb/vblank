# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `flat_map` on an Array the game changes, given a block that gives an Array: the answer holds
# every Array the block gave, joined.
class TestFlatMapOfAnArray < Minitest::Test
  include RubyAnswers

  def test_sum_and_size_of_pairs_the_block_gives
    agrees("marks.flat_map", reads: %i[marks total count], passes: 5, on: COMPILER) do
      marks = Array.new(capacity: 8)
      n = 0
      total = count = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 4
        marks << n
        pairs = marks.flat_map { |x| [x, x + n] }
        total += pairs.sum
        count = pairs.size
      end
    end
  end

  def test_each_over_the_joined_items_and_an_index_read
    agrees("marks.flat_map each", reads: %i[seen at], passes: 5, on: COMPILER) do
      marks = Array.new(capacity: 6)
      n = 0
      seen = at = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 3
        marks << n
        pairs = marks.flat_map { |x| [x, x * 2, 7] }
        seen = 0
        pairs.each { |item| seen += item }
        at = pairs[pairs.size - 2]
      end
    end
  end

  def test_blocks_that_give_arrays_of_different_lengths
    agrees("marks.flat_map lengths", reads: %i[count total], passes: 6, on: COMPILER) do
      marks = Array.new(capacity: 6)
      n = 0
      count = total = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 4
        marks << n
        out = marks.flat_map { |x| x.odd? ? [x, x + n] : [x] }
        count = out.size
        total = out.sum
      end
    end
  end

  def test_three_lengths_chosen_by_elsif
    agrees("marks.flat_map elsif", reads: %i[count total], passes: 8, on: COMPILER) do
      marks = Array.new(capacity: 8)
      n = 0
      count = total = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 5
        marks << n
        out = marks.flat_map do |x|
          if x % 3 == 0
            [x, x, x]
          elsif x % 3 == 1
            []
          else
            [x * 10]
          end
        end
        count = out.size
        total = out.sum
      end
    end
  end

  def test_flat_map_of_nothing_gives_nothing
    agrees("marks.flat_map empty", reads: %i[count], passes: 3, on: COMPILER) do
      marks = Array.new(capacity: 4)
      count = 1
      game_loop do
        count = marks.flat_map { |x| [x, x] }.size
      end
    end
  end
end
