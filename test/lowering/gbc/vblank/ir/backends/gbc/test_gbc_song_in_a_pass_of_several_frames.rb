# frozen_string_literal: true

require "test_helper"

# A song on a sound driver's timer while the game's pass takes several frames (a menu drawn
# every pass), held to the interpreter for 300 frames. A wake that comes due in a frame the pass
# is still running in is held for that blank's copies and played after them. The checked run
# (GBC::TimerWakeOrder) once took the blank that ended the game's last wait for the one its pass
# ended on, and wanted the wake played as the next pass began.
class TestGBCSongInAPassOfSeveralFrames < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  def test_the_cartridge_plays_every_wake_of_the_song_as_the_interpreter_does
    tune = Score.new(tempo: 132, ticks_per_beat: 2, length: 24, parts: [
                       Part.new(notes: [Note.new(at: 0, key: :E5, length: 1), Note.new(at: 1, key: :G5, length: 1),
                                        Note.new(at: 2, key: :A5, length: 2)])
                     ])
    game = VBlank.game("SLOWPASS", consoles: %i[gbc]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r
      music = songs :music, [tune]
      clear_screen :black
      draw_text "HELLO", :center, 20, :white
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 2
        menu :tunes, at: [40, 80], color: :gray, picked: :yellow do |items|
          7.times { |at| items.item "TUNE #{at}" }
        end
      end
    end

    assert game_player.run(game.program(console: :gbc), frames: 300)
  end
end
