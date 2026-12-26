# frozen_string_literal: true

require "test_helper"
require "number_digit_cost_games"

# What numbers that do not change cost a pass on the Sega Genesis, measured in the emulator. The
# budget is a hundredth of a frame for two numbers: a compare each, and their sprites placed as the
# same digits written as words are.
class TestNumberDigitsCostGenesis < Minitest::Test
  BOUND = 0.01

  def test_numbers_that_do_not_change_cost_what_their_digits_as_words_cost
    share = NumberDigitCostGames.share_beyond_fixed_words(:genesis)

    assert_operator share, :<, BOUND, "two numbers cost #{(share * 100).round(2)}% of a frame more than their digits as words"
  end
end
