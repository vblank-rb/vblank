# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stand_in_clock_tests"

# Time, Date and DateTime read the clock this console's cartridge keeps (StandInClockTests).
class TestStandInClockOnTheAdvance < Minitest::Test
  include RubyAnswers
  include StandInClockTests
end
