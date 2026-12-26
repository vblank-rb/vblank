# frozen_string_literal: true

require "test_helper"
require "word_lines_cost_games"

# What keeping the record of a line of words costs a pass on the Sega Genesis, measured in the
# emulator. No retail game has this job, so the budget is for the work it is: a flag for each
# line that a run clears, sets and shows, and a copy of each number. A line whose sprites are
# placed afresh because its test reads a flag would cost many times this.
class TestWordLinesCostGenesis < Minitest::Test
  BOUND = 0.0125

  def test_five_lines_that_stand_still_cost_little_more_under_a_test_than_declared
    share = WordLinesCostGames.share_of_keeping_records(:genesis)

    assert_operator share, :<, BOUND, "the records of five lines take #{(share * 100).round(2)}% of a frame"
  end
end
