# frozen_string_literal: true

require "test_helper"

# A `song` block in a game whose sound driver names a timer plays on the timer, as a Score does: the
# driver's wakes play it, and every run holds the game to the interpreter for 120 frames.
class TestSongBlockOnATimer < Minitest::Test
  private def game(timer:)
    VBlank.game("BLOCKTIMER", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r if timer
      song :tune do
        tempo 132
        voice(:lead) { |v| v.note :E5, :quarter; v.note :G5, :quarter }
        voice(:bass) { |v| v.volume 6; v.note :C4, :half }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune if pass == 2
      end
    end
  end

  def test_a_song_block_is_on_the_timer_the_driver_names
    assert_predicate VBlank::IR::SoundTimeline.of(game(timer: true).program(console: :gba)), :timer?
    refute_predicate VBlank::IR::SoundTimeline.of(game(timer: false).program(console: :gba)), :timer?
  end

  def test_every_run_plays_it_as_the_interpreter_does
    assert game_player.run(game(timer: true).program(console: VBlank::Testing.console), frames: 120)
  end
end
