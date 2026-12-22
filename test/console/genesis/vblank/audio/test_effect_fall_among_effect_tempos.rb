# frozen_string_literal: true

require "test_helper"

# A sound effect's note that falls (`fall:`), in a game whose effects have different tempos, so
# that each effect is laid out on the sound timer's wakes. The fall's times are ticks of its own
# Score, so they stay as long as they are where all effects share one tempo, and the Genesis
# build plays them as the interpreter does.
class TestEffectFallAmongEffectTempos < Minitest::Test
  Score = VBlank::Audio::Score
  Note = Score::Note

  private def falling(tempo)
    note = Note.new(at: 0, key: :A4, length: 24, volume: 15, fall: { steps: 1, every: 4 })
    Score.new(tempo: tempo, plays_once: true, parts: [Score::Part.new(notes: [note])])
  end

  private def plain(tempo)
    Score.new(tempo: tempo, plays_once: true, parts: [Score::Part.new(notes: [Note.new(at: 0, key: :E5, length: 6)])])
  end

  private def game(other_tempo)
    effects = { falls: falling(100), other: plain(other_tempo) }
    VBlank.game("FALLTEMPOS", consoles: %i[genesis]) do
      screen :bitmap
      enable_sound
      sound_driver
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :falls if pass == 2
        sfx.play :other if pass == 4
      end
    end
  end

  # The fall the note is struck with, as the run's build and the interpreter both log it.
  private def struck_fall(other_tempo)
    player = game_player.run(game(other_tempo).program(console: VBlank::Testing.console), frames: 90)
    voice = player.audio.find { |entry| entry.first == :voice && entry[3].positive? && entry[2] == :"sfx.falls" }
    voice.fetch(10)
  end

  def test_an_effects_fall_keeps_its_length_among_effects_of_other_tempos
    assert_equal struck_fall(100), struck_fall(173)
  end
end
