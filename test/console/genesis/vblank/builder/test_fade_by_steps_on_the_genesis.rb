# frozen_string_literal: true

require "test_helper"
require "fade_by_steps_tests"

# The tests of FadeByStepsTests on the Sega Genesis, whose 8 shades of a channel the module reads
# from the console's description.
class TestFadeByStepsOnTheGenesis < Minitest::Test
  include FadeByStepsTests

  private def console = :genesis
end
