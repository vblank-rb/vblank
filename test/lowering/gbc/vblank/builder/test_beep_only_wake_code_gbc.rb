# frozen_string_literal: true

require "test_helper"
require "beep_only_wake_code"

# The wake code of a beep-only game on the Game Boy Color.
class TestBeepOnlyWakeCodeOnTheColor < Minitest::Test
  include BeepOnlyWakeCode

  private def wake_console = :gbc

  private def wake_code?(cartridge) = cartridge.built.code.keys.any? { |label| label.to_s.start_with?("rt_timer_") }
end
