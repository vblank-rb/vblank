# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A whole number the game works out compared by order with a fraction it works out too: Ruby's
# answer is exact, so `3 < 3.25` holds and `3 >= 3.25` does not, where the console keeps the
# fraction in its own number of bits.
class TestWholeNumberComparedWithAFraction < Minitest::Test
  include RubyAnswers

  def test_orders_of_a_whole_number_and_a_fraction_that_are_both_worked_out
    agrees("n against a fraction through every order", reads: %i[lt le gt ge], passes: 12, on: COMPILER) do
      n = 0
      lt = le = gt = ge = 0
      game_loop do
        n += 1
        shown = n * 0.25
        whole = n / 4
        lt += 1 if whole < shown
        le += 1 if whole <= shown
        gt += 1 if shown > whole
        ge += 1 if shown >= whole
        lt += 10 if shown < whole
        ge += 10 if whole >= shown
      end
    end
  end

  def test_a_whole_number_beyond_what_a_fraction_holds_is_compared_exactly
    agrees("40000 against a fraction", reads: %i[lt gt], passes: 6, on: COMPILER) do
      n = 0
      lt = gt = 0
      big = 40_000
      game_loop do
        n += 1
        shown = n * 0.5
        lt += 1 if big < shown
        gt += 1 if big > shown
      end
    end
  end

  def test_a_fraction_at_the_top_of_its_range_is_compared_exactly
    agrees("n against 32767.25", reads: %i[lt ge], passes: 4, on: COMPILER) do
      n = 0
      lt = ge = 0
      game_loop do
        n += 1
        shown = 32_767.25 + (n * 0.0)
        lt += 1 if n < shown
        ge += 1 if n >= shown
      end
    end
  end
end
