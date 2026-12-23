# frozen_string_literal: true

require "test_helper"
require "fade_by_steps_tests"

# The tests of FadeByStepsTests on the Game Boy Advance. The cartridge is held to the interpreter in
# test/lowering/gba.
class TestFadeByStepsOnTheAdvance < Minitest::Test
  include FadeByStepsTests

  private def console = :gba
end
