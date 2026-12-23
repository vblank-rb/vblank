# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on the Super Nintendo, which shows all 31 steps.
class TestTimedFadeByChannelOnTheSuperNintendo < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :snes
end
