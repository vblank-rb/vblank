# frozen_string_literal: true

require "test_helper"
require "sound_at_call_on_the_timer_game"

# `now: true` for a song on DOS with a sound driver on its timer: the song starts at the
# call, at the music volume set by then. DOS refuses a sound effect asked so on a timer.
class TestSoundAtCallOnTheTimerOnDOS < Minitest::Test
  include SoundAtCallOnTheTimerGame

  private def timer_console = :dos

  private def long_turns = 20_000

  def test_a_call_takes_the_volume_set_by_then
    [%i[mute now_song], %i[now_song mute], %i[quieter now_song]].each do |asks|
      [1, 2].each do |wakes|
        assert game_player.run(mixed_game(asks, wakes: wakes, after: long_turns), frames: 30), "#{asks} #{wakes}"
      end
    end
  end
end
