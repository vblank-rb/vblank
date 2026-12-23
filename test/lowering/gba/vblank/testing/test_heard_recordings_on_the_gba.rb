# frozen_string_literal: true

require "test_helper"
require "heard_recording_tests"

# Recordings held to the original's on the Advance, whose emulator plays the voice alone.
class TestHeardRecordingsOnTheAdvance < Minitest::Test
  include HeardRecordingTests

  private def console = :gba

  private def recording_voice = :sample_a

  # A pitch is read only of recordings heard alone, so a choice of voices that mixes one with
  # another says it was not.
  def test_a_recording_chosen_beside_another_voice_is_listed_as_not_compared
    flat = recording_game(rate: FLAT_RATE)

    compared = compared_with(flat, recording_game, hearing: [%i[sample_a square1], %i[sample_a square1]])

    assert_match(/Not compared: the pitch of the recordings/, VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" "))
  end
end
