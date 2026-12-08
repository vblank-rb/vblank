# frozen_string_literal: true

require "test_helper"
require "clock_tests"

# The date and time, read by the game, on DOS: the tests every console with a clock plays
# (ClockTests in test/clock_tests.rb). A PC always has a clock, so the test of a cartridge with
# none cannot hold here, and one that says the clock is there takes its place.
class TestClockOnDOS < Minitest::Test
  include ClockTests

  undef_method :test_with_no_clock_the_game_is_told_so_and_reads_zeros

  # A run never given a time still has a clock, and it was set: the game reads the date the PC
  # starts on (IR::Clock::UNTOLD_START) rather than zeros.
  def test_a_run_never_given_a_time_still_has_a_clock
    assert_equal({ present: 1, set: 1, hour: 0 }, answers(game_player.run(asking_program, frames: 2)))
  end
end
