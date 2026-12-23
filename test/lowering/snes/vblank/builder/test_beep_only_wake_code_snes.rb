# frozen_string_literal: true

require "test_helper"
require "beep_only_wake_code"

# The wake code of a beep-only game on the Super Nintendo.
class TestBeepOnlyWakeCodeOnTheSuperNintendo < Minitest::Test
  include BeepOnlyWakeCode

  private def wake_console = :snes

  private def wake_code?(cartridge) = cartridge.built.code.keys.any? { |label| label.to_s.start_with?("rt_spc_") }
end
