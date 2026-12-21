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

  # What each console's emulator hands over short of the frames it ran for, in samples at the
  # console's rate, as measured on a silent game after each of the first 400 frames
  # (SoundRecording::MOST_SHORT_AT_START_SAMPLES): one sample more is a note's start gone.
  MEASURED_SHORTFALL_SAMPLES = { gba: 634, gbc: 0, snes: 114, genesis: 1, ps1: 0, dos: 0 }.freeze

  MEASURED_SHORTFALL_SAMPLES.each do |console, most|
    define_method(:"test_a_#{console}_shortfall_of_#{most}_samples_is_made_up") do
      heard = SoundRecording.heard_in(reader_for(console, short_by: most), frames: FRAMES)

      assert_equal Array.new(most, 0), heard.samples.first(most)
    end

    define_method(:"test_a_#{console}_shortfall_of_#{most + 1}_samples_is_refused") do
      error = assert_raises(ArgumentError) { SoundRecording.heard_in(reader_for(console, short_by: most + 1), frames: FRAMES) }

      assert_match "start", error.message
    end
  end

  private def reader_for(console, short_by:)
    rate = SoundRecording::CARTRIDGE_RATES.fetch(console)
    wanted = (FRAMES * VBlank::Console.described(console).frame_seconds * rate).round
    Emulator.new(console, Array.new((wanted - short_by) * 2, 100))
  end
end
