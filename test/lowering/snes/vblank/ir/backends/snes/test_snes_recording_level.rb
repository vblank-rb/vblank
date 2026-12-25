# frozen_string_literal: true

require "test_helper"
require "stringio"
require "clipping_games"

# How loud a game's recording is on the Super Nintendo: half the most the chip puts out, so that a
# chord of one recording fits, with each volume a game names a step down from there.
class TestSNESRecordingLevel < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  TOP = 32_767

  # The furthest a single recording at full scale, played at +volume+, gets from nought.
  private def peak_at(volume)
    rom = VBlank.build("LEVEL", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "L", 8, 8, :white
      tone = sample :tone, pcm: ClippingGames::FULL_SCALE_SINE, rate: 8192
      frame = 0
      game_loop do
        tone.play volume: volume if frame == 2
        frame += 1
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(30)
    peak = reader.audio_samples.map(&:abs).max
    reader.close
    peak
  end

  def test_a_recording_at_full_reaches_about_half_the_most_the_chip_puts_out
    assert_in_delta TOP / 2, peak_at(:full), TOP / 40
  end

  def test_each_volume_is_its_share_of_full
    full = peak_at(:full)

    assert_in_delta full / 2, peak_at(:half), full / 50
    assert_in_delta full / 4, peak_at(:quarter), full / 50
  end

  def test_two_recordings_at_full_scale_together_are_not_cut_off
    reading = clipping_of(recording_game(:snes, pcm: FULL_SCALE_SQUARE, voices: 2))

    assert_equal 0, reading.samples
  end

  def test_one_recording_at_full_scale_fits_under_a_square_and_two_do_not
    assert_only_the_sum_past_the_mixer_is_reported(:snes, fits: [FULL_SCALE_SQUARE, 1],
                                                          cuts: [FULL_SCALE_SQUARE, 2], beep: true)
  end
end
