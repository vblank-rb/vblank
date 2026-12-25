# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on DOS, where the framework's own mix holds the recordings to a byte.
class TestClippedSoundOnDOS < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_recordings_that_sum_past_the_mix_are_reported
    assert_only_the_sum_past_the_mixer_is_reported(:dos, fits: [ClippingGames.sine(60), 2], cuts: [ClippingGames.sine(70), 2])
  end

  # The wave and noise voices are added after the recordings' sum is held, which moves the cut
  # off its level in what the card puts out.
  def test_a_cut_under_a_beep_is_reported
    assert_only_the_sum_past_the_mixer_is_reported(:dos, fits: [ClippingGames.sine(60), 2],
                                                         cuts: [ClippingGames.sine(70), 2], beep: true)
  end

  def test_a_silent_game_is_not_listened_to
    assert_a_silent_game_is_not_listened_to(:dos)
  end

  def test_the_profile_tells_it
    assert_the_profile_tells_it(:dos, voices: 3)
  end

  def test_one_loud_sound_alone_is_not
    assert_one_loud_sound_alone_is_not_reported(:dos)
  end

  def test_a_game_turned_all_the_way_down_cuts_nothing_off
    pcm = ClippingGames.sine(127)
    rom = VBlank.build("MUTE", console: :dos, sound: { main_volume: 0 }, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      draw_text "M", 8, 8, :white
      tone = sample :tone, pcm: pcm, rate: 8192
      frame = 0
      game_loop do
        3.times { tone.play } if frame == 2
        frame += 1
      end
    end

    assert_equal 0, clipping_of(rom).samples
  end
end
