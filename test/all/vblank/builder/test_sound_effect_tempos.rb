# frozen_string_literal: true

require "test_helper"

# A game that names no rate for its sound timer can give its sound effects any tempos, and one
# whose tempo changes: the build lays each effect out on the timer's wakes. Every run plays the
# game and is held to the interpreter.
class TestSoundEffectTempos < Minitest::Test
  Score = VBlank::Audio::Score
  Note = Score::Note

  # The Super Nintendo's default of 500 wakes a second is more than its sound program can play a
  # game's effects at, so its game is built at the rate that console will have instead.
  class AtPlayableRate < VBlank::Builder
    PLAYABLE_SNES_RATE = Rational(8000, 133)

    def initialize(**)
      super
      @console = @console.with(sound_timer_rate: PLAYABLE_SNES_RATE) if VBlank::Testing.console == :snes
    end
  end

  private def score(tempo)
    notes = %i[C4 E4 G4 C5].each_with_index.map { |key, n| Note.new(at: n * 6, key: key, length: 4) }
    Score.new(tempo: tempo, plays_once: true, parts: [Score::Part.new(notes: notes)])
  end

  private def effects
    { slow: score(100), fast: score(150), odd: score(173), changing: score([[0, 90], [6, 210], [13, 147]]) }
  end

  private def program
    played = effects
    builder = AtPlayableRate.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver
      sfx = sound_effects :sfx, played
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :slow if pass == 2
        sfx.play :fast if pass == 4
        sfx.play :odd if pass == 8
        sfx.play :changing if pass == 12
        sfx.play :slow if pass == 30
      end
    end
    builder.finalize_program
    builder.program
  end

  # Effects sounding at once, at different tempos, and one cut off and asked for again.
  def test_effects_of_different_tempos_play_as_the_interpreter_does
    player = game_player.run(program, frames: 120)

    started = player.audio.select { |entry| entry.first == :sound_effect }.map(&:last)
    assert_equal %i[sfx.slow sfx.fast sfx.odd sfx.changing sfx.slow], started
  end
end
