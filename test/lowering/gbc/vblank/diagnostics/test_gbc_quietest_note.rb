# frozen_string_literal: true

require "test_helper"
require "stringio"

# The level a Color voice is held under to count as silent
# (HeardComparison::COLOR_UNUSED_VOICE_DB, the chip's pop) must be under every note the chip can
# play, or the comparison would hide a note one build lacks. The quietest note is the wave
# voice's smallest wave (two neighbouring steps of its sixteen, 8 and 7) at a quarter of its
# volume under the main volume's lowest step that sounds (1: step 0 sounds nothing at all), read
# as the comparison reads it. Played in libmgba.
class TestGBCQuietestNote < Minitest::Test
  SoundMatch = VBlank::Diagnostics::SoundMatch
  SMALLEST_WAVE = ([8, 7] * 16).freeze
  FRAMES = 90

  # The wave voice's sound over FRAMES frames, with a note on pass 20 where +shape+ is given.
  private def wave_alone(shape, main_volume:)
    rom = VBlank.build("QUIETEST", console: :gbc, out: StringIO.new, err: StringIO.new,
                                              sound: { main_volume: main_volume }) do
      pass = 0
      game_loop do
        pass += 1
        wave SMALLEST_WAVE, 440, volume: :quarter if shape && pass == 20
      end
    end
    reader = VBlank::Playthroughs::Playthrough.power_on(rom)
    reader.hearing(only: [:wave])
    reader.step(FRAMES)
    VBlank::Diagnostics::SoundRecording.heard_in(reader, frames: FRAMES)
  ensure
    reader&.close
  end

  private def loudest_block_db(recording)
    envelope = SoundMatch.const_get(:Side).new(recording).envelope
    settled = envelope.drop((SoundMatch::SETTLING_SECONDS / SoundMatch::ENVELOPE_SECONDS).ceil)
    settled.map { |value| value.positive? ? 20 * Math.log10(value) : -200.0 }.max
  end

  def test_the_quietest_note_is_over_the_silent_level
    level = VBlank::Playthroughs::HeardComparison::COLOR_UNUSED_VOICE_DB

    assert_operator loudest_block_db(wave_alone(true, main_volume: 1)), :>, level + 1.0
  end

  # Nearest wrong: that note missing from one build is a difference, with the silent level given.
  def test_the_quietest_note_missing_from_one_recording_is_a_missing_note
    with_note = wave_alone(true, main_volume: 1)
    without = wave_alone(false, main_volume: 1)
    result = SoundMatch.compare(with_note, without, silent_below_db: VBlank::Playthroughs::HeardComparison::COLOR_UNUSED_VOICE_DB)

    assert_includes result.differences.map(&:kind), :missing_note
  end

  # The lowest main volume sounds nothing, so no note under the silent level can be made with it.
  def test_the_lowest_main_volume_sounds_nothing
    assert_operator loudest_block_db(wave_alone(true, main_volume: 0)), :<=, -150.0
  end
end
