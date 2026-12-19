# frozen_string_literal: true

require "test_helper"

# What a game with named sound effects (`sound_effects`, played with `play`) is told when the
# Z80's player cannot make it yet. The effects themselves are test_genesis_z80_sound_effects.rb's.
class TestGenesisZ80Effects < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  private def tune = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 4)])])

  private def effect = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 2)])])

  private def program_with_an_effect(volume: false, effect_score: effect)
    song = tune
    game = VBlank.game("Z80 EFFECT", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [song]
      sfx = sound_effects :sfx, { hit: effect_score }
      count = 0
      game_loop do
        tunes.play 0
        music_volume 50 if volume && count == 1
        sfx.play :hit if count == 6
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def refusal_of(program, holds_voices: true)
    Driver.with_clock_driver_built(plays_songs: true, holds_voices: holds_voices) { Genesis::HeadlessRun.new.run(program, frames: 20) }
    nil
  rescue Genesis::Lowering::NotMadeYet => e
    e
  end

  def test_a_player_built_without_room_for_sound_effects_refuses_a_game_that_has_them
    error = refusal_of(program_with_an_effect, holds_voices: false)

    assert_kind_of Genesis::Lowering::NotMadeYet, error
    assert_includes error.message, "sound effects"
  end

  def test_a_player_with_room_for_them_plays_the_game
    assert_nil refusal_of(program_with_an_effect)
  end

  def test_an_effect_in_a_game_that_sets_the_music_volume_is_refused_in_plain_words
    error = refusal_of(program_with_an_effect(volume: true))

    assert_includes error.message, "music_volume"
  end

  def test_an_effect_whose_note_falls_is_refused_in_plain_words
    falling = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true,
                        parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 2, volume: 12, fall: { steps: 2, every: 1, after: 1 })])])
    error = refusal_of(program_with_an_effect(effect_score: falling))

    assert_includes error.message, "falls"
  end

  def test_a_song_that_slides_in_a_game_with_sound_effects_is_refused_in_plain_words
    sliding = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true,
                        parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 4, slide_up: :fast)])])
    song = sliding
    effect_score = effect
    game = VBlank.game("Z80 SLIDE", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [song]
      sound_effects :sfx, { hit: effect_score }
      count = 0
      game_loop do
        tunes.play 0
        count += 1
        wait_vblank
      end
    end
    error = refusal_of(game.program(console: :genesis))

    assert_includes error.message, "slides"
  end

  def test_the_interpreter_plays_the_effect
    log = Reference.new.run(program_with_an_effect, frames: 20).audio

    assert_includes log.map(&:first), :sound_effect
  end
end
