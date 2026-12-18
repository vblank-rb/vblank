# frozen_string_literal: true

require "test_helper"

# Named sound effects (`sound_effects`, played with `play`) with the Z80 playing the songs
# (Runtime::ClockPlayer). They are not made on the Z80 yet: an effect is a song of its own that any
# number of can be sounding at once, each claiming the voices its priority wins and giving them
# back as it ends, so it needs a record of its parts' places for each effect the game has, and the
# Z80's 8 KB has none to spare once the songs, the music volume and the game's own sounds are in it
# (test_genesis_z80_ram_map.rb holds the map). Until that is planned, a game that has one is refused
# in plain words. The game's own sounds (`beep`, `noise`) are made: test_genesis_z80_own_sounds.rb.
class TestGenesisZ80Effects < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  private def program_with_an_effect
    tune = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 4)])])
    effect = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 2)])])
    game = VBlank.game("Z80 EFFECT", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [tune]
      sfx = sound_effects :sfx, { hit: effect }
      count = 0
      game_loop do
        tunes.play 0
        sfx.play :hit if count == 6
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  def test_a_game_with_a_sound_effect_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_with_an_effect, frames: 20) }
    end

    assert_includes error.message, "sound effects"
  end

  # The interpreter plays the effect: the refusal is the Z80's alone.
  def test_the_interpreter_plays_the_effect_the_z80_refuses
    log = Reference.new.run(program_with_an_effect, frames: 20).audio

    assert_includes log.map(&:first), :sound_effect
  end
end
