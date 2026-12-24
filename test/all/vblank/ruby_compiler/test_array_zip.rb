# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `zip` of Arrays that setup makes and nothing changes: an Array of pairs known when the game
# is built.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestArrayZip < Minitest::Test
  include RubyAnswers

  def test_zip_of_two_arrays_is_walked_pair_by_pair
    agrees("zip of two Arrays, each", reads: %i[total], passes: 3, on: COMPILER) do
      numbers = [1, 2, 3]
      weights = [10, 20, 30]
      total = 0
      game_loop do
        numbers.zip(weights).each { |number, weight| total += (number * weight) + total }
      end
    end
  end

  def test_zip_of_three_arrays_takes_apart_the_nested_items
    agrees("zip of three Arrays", reads: %i[total], passes: 3, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [4, 5, 6]
      pairs = [[7, 8], [9, 10], [11, 12]]
      total = 0
      game_loop do
        xs.zip(ys, pairs).each { |x, y, (a, b)| total += (x * y) - a + b }
      end
    end
  end

  def test_zip_of_an_array_with_arrays_of_variables
    agrees("zip with Arrays of variables", reads: %i[total], passes: 3, on: COMPILER) do
      numbers = [5, 6]
      answers = [[var(:first, 2), var(:second, 3)], [var(:third, 4), var(:fourth, 5)]]
      total = 0
      game_loop do
        total += 1
        numbers.zip(answers).each { |number, (left, right)| total += (number * left) + right }
      end
    end
  end

  def test_zip_with_a_shorter_array_ends_with_nothing_in_the_pair
    agrees("zip with a shorter Array", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      xs = [1, 2, 3]
      ys = [4, 5]
      game_loop do
        xs.zip(ys).each { |x, y| total += x + (y || 100) }
      end
    end
  end

  def test_zip_with_an_item_array_the_game_changes_is_refused_not_read_as_built
    refused("zip pairs the game changes", /An Array the game changes/, on: :compiled) do
      xs = [1, 2]
      ys = [[4, 5], [6, 7]]
      total = 0
      game_loop do
        xs.zip(ys).each { |x, (a, b)| total += (x * a) + b }
        ys[0][0] = total % 50
      end
    end
  end

  def test_zip_of_an_array_the_game_changes_is_refused
    refused("zip of a changed Array", /An Array that the game changes, handed to `zip`/, on: :compiled) do
      xs = [1, 2]
      ys = [3, 4]
      total = 0
      game_loop do
        xs.zip(ys).each { |x, y| total += x + y }
        ys[0] += 1
      end
    end
  end

  def test_zip_with_a_longer_array_leaves_the_extra_items_out
    agrees("zip with a longer Array", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      xs = [1, 2]
      ys = [4, 5, 6]
      game_loop do
        xs.zip(ys).each { |x, y| total += x + y }
      end
    end
  end
end
