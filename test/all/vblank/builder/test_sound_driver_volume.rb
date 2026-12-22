# frozen_string_literal: true

require "test_helper"

# The music volume of a game whose sound driver names a timer, which each console's sound program
# remembers as last sent and sends again only when it moves.
class TestSoundDriverVolume < Minitest::Test
  # Turned down before the game loop, and back up in its first pass: what the console remembers
  # as sent must be what it did send, so the turn back up is sent too.
  def test_a_volume_set_before_the_loop_and_back_in_the_first_pass_is_heard
    assert game_player.run(volume_game(before: 40, inside: 100).program(console: VBlank::Testing.console), frames: 20)
    assert game_player.run(volume_game(before: 100, inside: 40).program(console: VBlank::Testing.console), frames: 20)
  end

  private def volume_game(before:, inside:)
    VBlank.game("VOLUME", consoles: %i[gba gbc genesis ps1 snes]) do
      enable_sound
      sound_driver interrupts_per_second: 125
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      music_volume before
      play_song :tune
      game_loop do
        music_volume inside
        wait_vblank
      end
    end
  end
end
