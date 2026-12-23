# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on the Sega Genesis, whose 8 shades of a channel the module
# reads from the console's description.
class TestTimedFadeByChannelOnTheGenesis < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :genesis
end
