# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on DOS.
class TestTimedFadeByChannelOnDOS < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :dos
end
