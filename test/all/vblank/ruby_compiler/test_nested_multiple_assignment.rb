# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `(a, b), (c, d) = pairs` takes each pair of an Array apart into its names, as Ruby does.
class TestNestedMultipleAssignment < Minitest::Test
  include RubyAnswers

  WRITES = { town: [[1, 2], 5], castle: [[3, 4], 6] }.freeze

  def test_pairs_of_a_constant_are_taken_apart
    agrees("(a, b), (c, d) = WRITES.values", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        (town_at, town_place), (castle_at, castle_place) = WRITES.values
        m += (town_at.first * 100) + (town_at.last * 10) + town_place + castle_at.first + castle_place
      end
    end
  end

  def test_a_nested_pair_inside_a_pair_is_taken_apart
    agrees("(a, (b, c)), d = ...", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        (a, (b, c)), d = [[1, [2, 3]], 4]
        m += (a * 1000) + (b * 100) + (c * 10) + d
      end
    end
  end

  def test_a_name_the_pair_lacks_is_nil
    agrees("(a, b), c = [1], 7", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        (a, b), c = [1], 7
        m += a + c
        m += 100 if b.nil?
      end
    end
  end
end
