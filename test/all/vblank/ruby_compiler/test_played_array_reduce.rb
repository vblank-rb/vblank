# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `reduce` and `inject` over an Array written out whose items the game works out (a test of
# each of a few numbers, a sum over them): folded item by item, as Ruby folds them.
class TestPlayedArrayReduce < Minitest::Test
  include RubyAnswers

  def test_reduce_with_an_operator_joins_tests_the_game_makes
    agrees("map of tests, reduce(:|)", reads: %i[hits], passes: 8) do
      screen :bitmap
      wanted = [2, 5, 6]
      n = 0
      hits = 0
      game_loop do
        n += 1
        hits += 1 if wanted.map { |each| n == each }.reduce(:|)
      end
    end
  end

  def test_inject_with_a_start_and_an_operator_adds_numbers_the_game_works_out
    agrees("map of sums, inject(0, :+)", reads: %i[total], passes: 4) do
      screen :bitmap
      steps = [1, 10, 100]
      n = 0
      total = 0
      game_loop do
        n += 1
        total = steps.map { |step| n * step }.inject(0, :+)
      end
    end
  end

  def test_reduce_with_an_operator_over_one_item_gives_that_item
    agrees("one item, reduce(:+)", reads: %i[total], passes: 3) do
      screen :bitmap
      n = 0
      total = 0
      game_loop do
        n += 1
        total = [n * 3].reduce(:+)
      end
    end
  end
end
