# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on the Game Boy Advance, which shows all 31 steps.
class TestTimedFadeByChannelOnTheAdvance < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :gba
end
