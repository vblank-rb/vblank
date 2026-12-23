# frozen_string_literal: true

require "test_helper"
require "beep_only_wake_code"

# The wake code of a beep-only game on the PlayStation.
class TestBeepOnlyWakeCodeOnThePlayStation < Minitest::Test
  include BeepOnlyWakeCode

  private def wake_console = :ps1

  private def wake_code?(cartridge) = cartridge.built.code.key?("rt_timer_start")
end
