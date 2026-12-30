# frozen_string_literal: true

require "test_helper"
require "sound_after_going_wrong_tests"

# The PlayStation's cartridge of a game that goes wrong while a song plays.
class TestSoundAfterGoingWrongOnThePlayStation < Minitest::Test
  include SoundAfterGoingWrong

  private def console = :ps1
end
