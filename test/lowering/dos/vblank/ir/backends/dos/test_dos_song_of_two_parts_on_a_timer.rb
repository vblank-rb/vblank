# frozen_string_literal: true

require "test_helper"

# A song of two parts on a sound driver's timer, on DOS, held to the interpreter for 200 frames.
# The card's retrace is stamped at the time it is scheduled for
# (ruby-dos-emulator/core/dosbox-vblank-probe.patch, vblank_event_clock). Stamped as the processor
# ran past it, a port access's delay late, a retrace read as a frame late and a wake looked like
# it ran between the retrace and the read of the counter.
class TestDOSSongOfTwoPartsOnATimer < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  private def song
    Score.new(tempo: 132, ticks_per_beat: 1, length: 12, parts: [
                Part.new(notes: [Note.new(at: 0, key: :E5, length: 1), Note.new(at: 1, key: :G5, length: 1),
                                 Note.new(at: 2, key: :C5, length: 2)]),
                Part.new(volume: 6, notes: [Note.new(at: 0, key: :C4, length: 4), Note.new(at: 4, key: :A3, length: 4)])
              ])
  end

  def test_the_cartridge_plays_every_wake_of_the_song_as_the_interpreter_does
    tune = song
    game = VBlank.game("TWOPARTS", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 8000 / 96r
      music = songs :music, [tune]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 2
      end
    end

    assert game_player.run(game.program(console: :dos), frames: 200)
  end
end
