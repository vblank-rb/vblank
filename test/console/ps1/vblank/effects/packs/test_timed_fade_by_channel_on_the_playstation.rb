# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on the PlayStation.
class TestTimedFadeByChannelOnThePlayStation < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :ps1
end
