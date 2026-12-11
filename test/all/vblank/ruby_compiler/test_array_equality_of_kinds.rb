# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `==`, `!=` and `eql?` of an Array of game numbers and an Array written with a Float or
# with numbers the game works out. Ruby's `==` takes 1.0 for 1 and `eql?` does not; each
# is held to Ruby's answer as every pass ends.
class TestArrayEqualityOfKinds < Minitest::Test
  include RubyAnswers

  def test_array_of_game_numbers_against_floats_and_worked_out_numbers
    agrees("counts == [..1.0..]", reads: %i[a b c d e f g h], passes: 4) do
      counts = [0, 1, 2]
      n = 0
      a = b = c = d = e = f = g = h = 0
      game_loop do
        n += 1
        counts[0] = n
        a = counts == [1.0, 1, 2] ? 1 : 2
        b = counts.eql?([1.0, 1, 2]) ? 1 : 2
        c = counts == [n, 1.5, 2] ? 1 : 2
        d = counts != [2.0, 1, 2] ? 1 : 2
        e = counts == [n + 0, 1, 2] ? 1 : 2
        f = counts.eql?([n, 1, 2]) ? 1 : 2
        g = [n, 1, 2] == [1, 1, 2] ? 1 : 2
        h = [n, 1] == counts ? 1 : 2
      end
    end
  end

  def test_two_arrays_worked_out_compared
    agrees("[a, b] == [c, d]", reads: %i[a b c d], passes: 4) do
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        a = [n, 2] == [n, 2] ? 1 : 2
        b = [n, 2] != [2, n] ? 1 : 2
        c = [n, 2].eql?([n, 2.0]) ? 1 : 2
        d = [n, 2] == [n, 2.0] ? 1 : 2
      end
    end
  end

  # Ruby asks the sizes first: an Array of two is not equal to one written with three items, and
  # no item is read.
  def test_arrays_of_different_sizes_are_not_equal
    agrees("l == [1, 1.0, 2] with l of 1 or 2 items", reads: %i[a], passes: 4) do
      l = [1]
      a = 0
      score = 0
      game_loop do
        score += 1
        l << score if l.size < 2
        a += 1 if l == [1, 1.0]
        a += 10 if l == [1, 1.0, 2]
        a += 100 if l != [1.0, 1, 2.0]
      end
    end
  end
end
