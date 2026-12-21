# frozen_string_literal: true

require "test_helper"

# A song on a sound driver's timer while the game's pass takes several frames (a menu drawn
# every pass), held to the interpreter for 300 frames. A wake that comes due in a frame the pass
# is still running in is held for that blank's copies and played after them. The checked run
# (GBC::TimerWakeOrder) once took the blank that ended the game's last wait for the one its pass
# ended on, and wanted the wake played as the next pass began.
#
# The song asked for in the first pass the game's loop makes is the other case: that pass's wait
# runs past the blank it was published for, while the menu's copies go on, so the blank that ends
# the pass is later than the one the request was stamped with, and a wake between the two must not
# hear it (Reference::SoundProgram#end_pass stamps it at the pass's end).
class TestGBCSongInAPassOfSeveralFrames < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  private def tune
    Score.new(tempo: 132, ticks_per_beat: 2, length: 24, parts: [
                Part.new(notes: [Note.new(at: 0, key: :E5, length: 1), Note.new(at: 1, key: :G5, length: 1),
                                 Note.new(at: 2, key: :A5, length: 2)])
              ])
  end

  # A game that asks for the song in its +asked_in+th trip round the loop, and draws a menu every
  # pass.
  private def game(asked_in)
    song = tune
    VBlank.game("SLOWPASS", consoles: %i[gbc]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r
      music = songs :music, [song]
      clear_screen :black
      draw_text "HELLO", :center, 20, :white
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == asked_in
        menu :tunes, at: [40, 80], color: :gray, picked: :yellow do |items|
          7.times { |at| items.item "TUNE #{at}" }
        end
      end
    end
  end

  def test_the_cartridge_plays_every_wake_of_the_song_as_the_interpreter_does
    assert game_player.run(game(2).program(console: :gbc), frames: 300)
  end

  def test_a_song_asked_for_in_the_first_trip_round_the_loop_starts_where_the_interpreter_starts_it
    assert game_player.run(game(1).program(console: :gbc), frames: 60)
  end
end
