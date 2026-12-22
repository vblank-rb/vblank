# frozen_string_literal: true

require "test_helper"
require "heard_recording_tests"

# Recordings held to the original's on the Super Nintendo, whose emulator plays the voice alone.
class TestHeardRecordingsOnTheSuperNintendo < Minitest::Test
  include HeardRecordingTests

  private def console = :snes

  private def recording_voice = :voice4 # Where this console's player puts a game's one sample
end
