# frozen_string_literal: true

require "test_helper"
require "clock_tests"

# Setting the clock, on DOS: the tests every console with a clock plays (ClockSetToTests in
# test/clock_tests.rb), less the one on a cartridge with no clock, which a PC never is. Setting a
# clock that was never told a time works on it like any other.
class TestClockSetToOnDOS < Minitest::Test
  include ClockSetToTests

  undef_method :test_setting_a_missing_clock_does_nothing

  def test_setting_a_clock_never_told_a_time_sets_it
    player = game_player.run(setting_program, frames: 4)

    assert_equal [1, 2031, 8], [player[:set], player[:year], player[:hour]]
  end
end
