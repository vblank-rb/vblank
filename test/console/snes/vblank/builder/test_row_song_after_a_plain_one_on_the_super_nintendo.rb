# frozen_string_literal: true

require "test_helper"

# On the Super Nintendo's sound timer, a song asked at a screen row after one asked plainly is the
# song playing from then on: a later hold and release go on with it.
class TestRowSongAfterAPlainOneOnTheSuperNintendo < Minitest::Test
  def test_a_row_song_after_a_plain_one_is_the_song_a_hold_goes_on_with
    assert game_player.run(game(row_on_pass: 30), frames: 120)
  end

  def test_a_row_song_asked_with_a_plain_one_leaves_the_plain_one_playing
    assert game_player.run(game(row_on_pass: 5), frames: 120)
  end

  private def game(row_on_pass:)
    VBlank.game("ROWSONG", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      song(:tune) { |s| s.voice(:lead) { |v| 16.times { v.note :C5, :quarter } } }
      song(:other) { |s| s.voice(:lead) { |v| 16.times { v.note :G4, :quarter } } }
      count = var(:count, 0)
      game_loop do
        play_song :tune if count == 5
        play_song :other, sent_after_rows: 100 if count == row_on_pass
        hold_music if count == 60
        release_music if count == 70
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end
end
