# frozen_string_literal: true

require "test_helper"

# A game that names a sound driver timer and plays no song, only a beep and a noise, still builds
# and plays on every console as the interpreter does: the timer runs with nothing for its wakes to
# play but what the game asks for itself.
class TestSoundDriverWithNoSong < Minitest::Test
  private def game
    VBlank.game("TIMERBEEP", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r
      define_sound :blip, frequency: 880, duty: :quarter, decay: :fast
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep :blip if pass == 3
        noise if pass == 9
        beep :blip if pass == 14
      end
    end
  end

  def test_every_run_plays_a_beep_and_a_noise_as_the_interpreter_does
    assert game_player.run(game.program(console: VBlank::Testing.console), frames: 40)
  end
end
