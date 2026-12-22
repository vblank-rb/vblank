# frozen_string_literal: true

require "test_helper"
require "heard_recording_tests"

# Recordings held to the original's on the Genesis, whose emulator plays the voice alone.
class TestHeardRecordingsOnTheGenesis < Minitest::Test
  include HeardRecordingTests

  private def console = :genesis

  private def recording_voice = :fm6
end
