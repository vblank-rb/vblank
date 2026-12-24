# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `each_slice(n).with_index` of an Array the game wrote: a round for each slice, handed the slice as
# an Array and its place, as Ruby's Enumerator walks it.
class TestWithIndexOfSlices < Minitest::Test
  include RubyAnswers

  def test_a_slice_is_walked_in_turn_with_its_place
    agrees("each_slice.with_index", reads: %i[total turns], passes: 6, on: COMPILER) do
      # var: numbers the game keeps each by itself, which plain numbers nothing writes are not.
      many = Array.new(8) { |n| var :"slice_number_#{n}", n + 1 }
      pass = 0
      total = turns = 0
      game_loop do
        pass += 1
        many.each_slice(3).with_index do |slice, turn|
          turns += turn
          slice.each { |number| total += number } if pass % 3 == turn
        end
      end
    end
  end

  def test_the_place_counts_from_the_first_slice_of_plain_numbers
    agrees("each_slice.with_index of numbers", reads: %i[weighted], passes: 2, on: COMPILER) do
      weighted = 0
      game_loop do
        [4, 5, 6, 7, 8].each_slice(2).with_index { |slice, at| weighted += slice.sum * (at + 1) }
      end
    end
  end
end
