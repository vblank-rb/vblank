# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on the Super Nintendo, where the sound chip holds the sum of its voices and turns it
# down afterwards.
class TestClippedSoundOnTheSuperNintendo < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  # The most the chip puts out at the main volume the game starts with, its highest.
  LIMIT = 32_511

  def test_recordings_that_sum_past_the_mix_are_reported
    assert_only_the_sum_past_the_mixer_is_reported(:snes, fits: [ClippingGames.sine(60), 2], cuts: [ClippingGames.sine(70), 2])
  end

  def test_sounds_shorter_than_a_frame_are_counted
    assert_sounds_shorter_than_a_frame_are_counted(:snes)
  end

  def test_a_silent_game_is_not_listened_to
    assert_a_silent_game_is_not_listened_to(:snes)
  end

  def test_the_profile_tells_it
    assert_the_profile_tells_it(:snes, voices: 3)
  end

  def test_one_loud_sound_alone_is_not
    assert_one_loud_sound_alone_is_not_reported(:snes)
  end

  # Loud noise meets the limit for a sample or two at a time, and each of those samples counts.
  def test_every_sample_at_the_chips_limit_is_counted
    random = Random.new(1)
    noise = Array.new(4096) { random.rand(-127..127) }
    rom = recording_game(:snes, pcm: noise, voices: 4)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(30)
    at_limit = reader.audio_samples.count { |sample| sample.abs >= LIMIT }
    reader.close

    assert_operator at_limit, :>, 0
    assert_equal at_limit, clipping_of(rom).samples
  end

  # A square at full scale in the chip's own format: one block that loops, eight samples at the
  # top and eight at the bottom.
  LOUD_SQUARE = [0xC3, 0x77, 0x77, 0x77, 0x77, 0x88, 0x88, 0x88, 0x88].pack("C*")

  def test_a_second_sound_turned_all_the_way_down_makes_no_sum
    assert_equal 0, clipping_of(muted_second_game(:snes, { brr: LOUD_SQUARE, brr_loop: 0 })).samples
  end

  # What the emulator hands over reaches the limit even so, and no sum was held.
  def test_one_voice_is_not_reported_where_its_output_reaches_the_limit
    rom = VBlank.build("LOUD", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "L", 8, 8, :white
      tone = sample :tone, brr: LOUD_SQUARE, brr_loop: 0, rate: 8192
      frame = 0
      game_loop do
        tone.play(loop: true) if frame == 2
        frame += 1
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(30)
    reached = reader.audio_samples.count { |sample| sample.abs >= LIMIT }
    reader.close

    assert_operator reached, :>, 0
    assert_equal 0, clipping_of(rom).samples
  end
end
