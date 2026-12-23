# frozen_string_literal: true

require "test_helper"
require "beep_only_wake_code"

# The wake code of a beep-only game on the Advance.
class TestBeepOnlyWakeCodeOnTheAdvance < Minitest::Test
  include BeepOnlyWakeCode

  private def wake_console = :gba

  private def wake_code?(cartridge) = !cartridge.built.sound_clock_places.nil?
end
