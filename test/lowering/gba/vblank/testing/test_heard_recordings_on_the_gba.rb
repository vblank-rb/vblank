# frozen_string_literal: true

require "test_helper"
require "heard_recording_tests"

# Recordings held to the original's on the Advance, whose emulator plays the voice alone.
class TestHeardRecordingsOnTheAdvance < Minitest::Test
  include HeardRecordingTests

  private def console = :gba

  private def recording_voice = :sample_a
end
