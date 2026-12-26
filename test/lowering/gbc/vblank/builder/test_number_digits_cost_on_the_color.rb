# frozen_string_literal: true

require "test_helper"
require "number_digit_cost_games"

# What numbers that do not change cost a pass on the Game Boy Color, measured in the emulator. The
# budget is a hundredth of a frame for two numbers: a compare each, and their sprites placed as the
# same digits written as words are.
class TestNumberDigitsCostGBC < Minitest::Test
  BOUND = 0.01

  # Four numbers that change on every pass, as shares of a frame the game is busy. A number kept in
  # variables is compared and copied on top of the work of its digits, so these hold each case to
  # what it cost when each sprite worked its own digit out as it was placed (BUILT_IN_SMALL is far
  # under that), with the compare and copies added.
  PICTURES_SMALL = 0.14
  BUILT_IN_SMALL = 0.17
  EVERY_DIGIT = 0.74

  def test_numbers_that_change_in_a_font_of_pictures_skip_the_columns_they_do_not_reach
    assert_busy_share_under(PICTURES_SMALL, base: 0, pictures: true)
  end

  def test_numbers_that_change_skip_the_columns_they_do_not_reach
    assert_busy_share_under(BUILT_IN_SMALL, base: 0, pictures: false)
  end

  def test_numbers_that_change_in_every_digit_cost_little_more_than_their_digits
    assert_busy_share_under(EVERY_DIGIT, base: 1000, pictures: false, step: 1111)
  end

  private def assert_busy_share_under(bound, **numbers)
    share = NumberDigitCostGames.busy_share_of_changing_numbers(:gbc, **numbers)

    assert_operator share, :<, bound, "four numbers that change take #{(share * 100).round(1)}% of a frame"
  end

  def test_numbers_that_do_not_change_cost_what_their_digits_as_words_cost
    share = NumberDigitCostGames.share_beyond_fixed_words(:gbc)

    assert_operator share, :<, BOUND, "two numbers cost #{(share * 100).round(2)}% of a frame more than their digits as words"
  end
end
