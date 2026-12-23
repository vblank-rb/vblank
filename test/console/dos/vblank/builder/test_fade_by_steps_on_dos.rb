# frozen_string_literal: true

require "test_helper"
require "fade_by_steps_tests"

# The tests of FadeByStepsTests on DOS.
class TestFadeByStepsOnDOS < Minitest::Test
  include FadeByStepsTests

  private def console = :dos
end
