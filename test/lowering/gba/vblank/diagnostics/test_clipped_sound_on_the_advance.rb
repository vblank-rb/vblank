# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on the Advance, where the framework's own mix holds the recordings to a byte.
class TestClippedSoundOnTheAdvance < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_recordings_that_sum_past_the_mix_are_reported
    assert_only_the_sum_past_the_mixer_is_reported(:gba, fits: [ClippingGames.sine(60), 2], cuts: [ClippingGames.sine(70), 2])
  end

  def test_sounds_shorter_than_a_frame_are_counted
    assert_sounds_shorter_than_a_frame_are_counted(:gba)
  end

  def test_a_second_sound_turned_all_the_way_down_makes_no_sum
    assert_equal 0, clipping_of(muted_second_game(:gba, { pcm: FULL_SCALE_SQUARE })).samples
  end

  def test_a_silent_game_is_not_listened_to
    assert_a_silent_game_is_not_listened_to(:gba)
  end

  def test_the_profile_tells_it
    assert_the_profile_tells_it(:gba, voices: 3)
  end

  def test_one_loud_sound_alone_is_not
    assert_one_loud_sound_alone_is_not_reported(:gba)
  end
end
