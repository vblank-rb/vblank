# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `min`, `max` and `minmax` of an Array written out whose items are fractions the game works
# out each pass, held to Ruby's answer. The compare must see the whole fixed-point value, so
# 2.25 is more than 2.0 and -0.5 is less than 0.
class TestExtremesOfFractions < Minitest::Test
  include RubyAnswers

  def test_minmax_of_fractions_the_game_works_out
    agrees("minmax of fractions", reads: %i[low high], passes: 7, on: COMPILER) do
      n = 0
      low = high = 0.0
      game_loop do
        n += 1
        a = n * 0.5 - 1.75
        b = 1.25 - n * 0.25
        c = a * 0.5
        low, high = [a, b, c].minmax
      end
    end
  end

  # Same whole part, different fraction part: only the whole fixed-point value tells them apart.
  def test_minmax_of_fractions_sharing_a_whole_part
    agrees("minmax same whole part", reads: %i[low high], passes: 5, on: COMPILER) do
      n = 0
      low = high = 0.0
      game_loop do
        n += 1
        a = 2.0 + n * 0.25
        low, high = [a, 2.5, 2.125].minmax
      end
    end
  end

  def test_min_and_max_of_fractions_with_negatives_and_equals
    agrees("min max of fractions", reads: %i[lo hi same], passes: 7, on: COMPILER) do
      n = 0
      lo = hi = same = 0.0
      game_loop do
        n += 1
        a = n * 0.5 - 1.75
        b = -a
        lo = [a, b, a].min
        hi = [a, b, 0.25].max
        same = [a, a].max
      end
    end
  end

  def test_whole_and_fraction_worked_out_together
    agrees("mixed", reads: %i[low high], passes: 7, on: COMPILER) do
      n = 0
      low = high = 0.0
      game_loop do
        n += 1
        a = n * 0.75
        b = n * 1.0 - 3.0
        low, high = [a, b, 1.5, 0.75 * n].minmax
      end
    end
  end
end
