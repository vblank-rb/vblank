# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on the PlayStation, where the sound chip holds the sum of its voices and turns it
# down afterwards. A recording plays at a quarter of a voice's top there, so it takes eight.
class TestClippedSoundOnThePlayStation < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_recordings_that_sum_past_the_mix_are_reported
    assert_only_the_sum_past_the_mixer_is_reported(:ps1, fits: [FULL_SCALE_SINE, 4], cuts: [FULL_SCALE_SINE, 8])
  end

  def test_a_silent_game_is_not_listened_to
    assert_a_silent_game_is_not_listened_to(:ps1)
  end

  def test_the_profile_tells_it
    assert_the_profile_tells_it(:ps1, voices: 8)
  end

  def test_one_loud_sound_alone_is_not
    assert_one_loud_sound_alone_is_not_reported(:ps1)
  end
end
