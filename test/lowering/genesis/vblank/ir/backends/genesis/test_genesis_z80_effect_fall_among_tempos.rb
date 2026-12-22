# frozen_string_literal: true

require "test_helper"

# The sound processor's player counts a fall in the laid-out ticks, and a game whose effects
# differ in tempo lays each effect out a tick a wake. That player does not take a fall in a sound
# effect at all, so the build refuses the game rather than playing the fall at the wake's pace.
class TestGenesisZ80EffectFallAmongTempos < Minitest::Test
  Score = VBlank::Audio::Score
  Note = Score::Note
  Genesis = VBlank::IR::Backends::Genesis

  private def program
    falls = Score.new(tempo: 100, plays_once: true,
                      parts: [Score::Part.new(notes: [Note.new(at: 0, key: :A4, length: 24, volume: 15, fall: { steps: 1, every: 4 })])])
    other = Score.new(tempo: 173, plays_once: true, parts: [Score::Part.new(notes: [Note.new(at: 0, key: :E5)])])
    VBlank.game("Z80FALLTEMPOS", consoles: %i[genesis]) do
      enable_sound
      sound_driver
      sfx = sound_effects :sfx, { falls: falls, other: other }
      game_loop { sfx.play :falls }
    end.program(console: :genesis)
  end

  def test_a_fall_in_an_effect_of_a_game_with_several_tempos_is_refused
    game = program
    error = assert_raises(Genesis::Lowering::NotMadeYet) { Genesis::Z80SongTable.new(game).data }

    assert_match(/notes falls/, error.message)
  end
end
