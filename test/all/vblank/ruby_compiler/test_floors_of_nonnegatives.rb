# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A divide Ruby rounds down is written as the plain divide where the lines above tested the number
# to be 0 or more (`:floors_of_nonnegatives`, IR::KnownSizes), or where it is a sum that stays 0 or
# more over the whole run. Each case plays as Ruby does, where the number is and is not known to be
# 0 or more.
class TestFloorsOfNonnegatives < Minitest::Test
  include RubyAnswers

  def test_digits_of_a_number_tested_to_be_big_enough
    agrees("steps divided by each power of ten it reaches", reads: %i[digits], passes: 40, on: COMPILER) do
      steps = 95
      digits = 0
      game_loop do
        steps += 7
        digits = 0
        [1000, 100, 10].each do |power|
          digits = (digits * 10) + ((steps / power) % 10) if steps >= power
        end
      end
    end
  end

  def test_a_number_that_goes_below_nought_rounds_down
    agrees("a negative number divided by 10 inside a test of 0 or more on another", reads: %i[low high], passes: 12, on: COMPILER) do
      a = 6
      low = 0
      high = 0
      game_loop do
        a -= 3
        low = a / 10
        high = a / 10 if a >= 0
      end
    end
  end

  def test_a_number_changed_after_the_test_rounds_down
    agrees("the number made negative between the test and the divide", reads: %i[m], passes: 8, on: COMPILER) do
      a = 5
      m = 0
      game_loop do
        a += 1
        if a >= 3
          a -= 9
          m = a / 4
        end
      end
    end
  end

  def test_a_test_of_a_different_number
    agrees("a divide of one number under a test of another", reads: %i[m], passes: 8, on: COMPILER) do
      a = 5
      b = -7
      m = 0
      game_loop do
        a += 1
        b += 2
        m = b / 3 if a >= 0
      end
    end
  end
  # A narrow cell keeps the low bits of what is written to it (a byte holding 200 reads -56, as the Arrays page says), so
  # the build takes no range from a write to one; the numbers here fit, and the divide stays Ruby's.
  def test_a_number_read_from_a_narrow_cell_is_divided_as_ruby_divides
    agrees("a byte cell written and read back, divided under a test of 0 or more", reads: %i[m n], passes: 4, on: COMPILER) do
      cells = Array.new(2, 0, width: :byte)
      m = 0
      n = 0
      passes_made = 0
      game_loop do
        passes_made += 1
        cells[0] = -100 + (passes_made * 40)
        n = cells[0]
        m = n / 10 if cells[0] >= 0
        m = n / 10 if n >= 0
      end
    end
  end

  def test_a_number_tested_then_made_negative_by_a_call
    agrees("a routine changes the number between the test and the divide", reads: %i[m], passes: 6, on: COMPILER) do
      a = 12
      m = 0
      func :flip do
        a = -a - 1
      end
      game_loop do
        if a >= 0
          call :flip
          m = a / 10
        end
        a += 25
      end
    end
  end

  def test_a_number_tested_then_changed_by_a_timer
    agrees("a timer changes the number between the test and the divide", reads: %i[m a], passes: 8, on: COMPILER) do
      a = 12
      m = 0
      game_loop do
        a += 3
        if a >= 0
          every(2) { a = -a - 1 }
          m = a / 10
        end
      end
    end
  end

  def test_a_divisor_that_is_negative
    agrees("divided by a negative number under a test of 0 or more", reads: %i[m], passes: 6, on: COMPILER) do
      a = 7
      m = 0
      game_loop do
        a += 4
        m = a / -3 if a >= 0
      end
    end
  end

  def test_a_divisor_of_nought_stops
    stops("divided by 0 under a test of 0 or more", "divided by 0", passes: 3, on: COMPILER) do
      a = 7
      m = 0
      game_loop do
        a += 4
        m = a / 0 if a >= 0
      end
    end
  end

  def test_a_number_near_the_top_of_32_bits
    agrees("2**31 - 1 less a few, divided by 10 and 7", reads: %i[m n], passes: 8, on: COMPILER) do
      a = 2_147_483_640
      m = 0
      n = 0
      game_loop do
        a += 1 if a < 2_147_483_647
        m = a / 10 if a >= 0
        n = a / 7 if a >= 5
      end
    end
  end

  def test_sums_that_stay_0_or_more_and_ones_that_do_not
    agrees("a masked count, a sum of it, an item of an Array and a sum that goes below 0", reads: %i[m n o low], passes: 40, on: COMPILER) do
      count = 0
      held = Array.new(4, 0)
      m = 0
      n = 0
      o = 0
      low = 0
      game_loop do
        count = (count + 7) & 63
        held[count & 3] = count * 5
        m = (count & 31) / 10
        n = ((count * 3) + 2) / 7
        o = held[count & 3] / 20
        low = ((count * 3) - 90) / 20
      end
    end
  end

  def test_a_fraction_of_0_or_more_and_one_that_goes_below
    agrees("fractions divided by whole numbers and rounded down", reads: %i[m n], passes: 12, on: COMPILER) do
      count = 0
      m = 0
      n = 0
      game_loop do
        count = (count + 1) & 15
        m = ((count * 1.5) / 4).floor
        n = (((count - 8) * 1.5) / 4).floor
      end
    end
  end

  # A loop's test is worked out again before every round, so it cannot use what was known before the loop.
  def test_a_while_test_that_divides_a_number_the_loop_changes
    agrees("a while test dividing a number its block lowers", reads: %i[a m], passes: 4, on: COMPILER) do
      a = 2
      m = 0
      game_loop do
        a += 3
        if a >= 0
          m = 0
          while a / 3 > -2
            a -= 2
            m += 1
          end
        end
      end
    end
  end

  def test_an_until_test_that_divides_a_number_the_loop_changes
    agrees("an until test dividing a number its block lowers", reads: %i[a m], passes: 4, on: COMPILER) do
      a = 2
      m = 0
      game_loop do
        a += 3
        if a >= 0
          m = 0
          until a / 3 <= -2
            a -= 2
            m += 1
          end
        end
      end
    end
  end
end
