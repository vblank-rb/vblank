# frozen_string_literal: true

require "test_helper"

# A cartridge's heard sound begins a little short of the frames it ran for: its emulator has handed
# over nothing for the first few milliseconds. SoundRecording.heard_in makes up that shortfall with
# silence, and only that much: a recording that is further short has lost a note's start, which
# silence would hide from the comparison.
class TestSoundRecordingStart < Minitest::Test
  SoundRecording = VBlank::Diagnostics::SoundRecording

  # What an emulator hands over: its console's name and the pairs of samples (left, right).
  Emulator = Struct.new(:console, :audio_samples)

  RATE = SoundRecording::CARTRIDGE_RATES.fetch(:gba)
  FRAMES = 60

  # The pairs an emulator that ran +FRAMES+ frames hands over, less +short_seconds+ at the start.
  private def reader_short_by(short_seconds)
    seconds = FRAMES * VBlank::Console.described(:gba).frame_seconds
    pairs = ((seconds - short_seconds) * RATE).round
    Emulator.new(:gba, Array.new(pairs * 2, 100))
  end

  def test_a_shortfall_of_a_few_milliseconds_at_the_start_is_made_up_with_silence
    heard = SoundRecording.heard_in(reader_short_by(0.010), frames: FRAMES)

    assert_equal 0, heard.samples.first
    assert_in_delta FRAMES * VBlank::Console.described(:gba).frame_seconds, heard.samples.size.fdiv(RATE), 0.001
  end

  # The shortfall measured on every console is 14 ms or under; 20 ms is a note's start gone.
  def test_a_shortfall_of_more_than_14_milliseconds_is_refused
    error = assert_raises(ArgumentError) { SoundRecording.heard_in(reader_short_by(0.020), frames: FRAMES) }

    assert_match "start", error.message
  end
end
