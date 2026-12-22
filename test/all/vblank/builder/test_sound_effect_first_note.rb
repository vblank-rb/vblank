# frozen_string_literal: true

require "test_helper"

# A sound effect's first note lasts as long as the old sound holds it, whatever moment the game
# asks for it, on a sound timer whose count the game leaves to the framework.
class TestSoundEffectFirstNote < Minitest::Test
  Score = VBlank::Audio::Score
  Note = Score::Note
  Part = Score::Part

  # The Super Nintendo's default of 500 wakes a second is more than its sound program can play a
  # game's effects at, so its game is built at the rate that console will have instead.
  class AtPlayableRate < VBlank::Builder
    PLAYABLE_SNES_RATE = Rational(8000, 133)

    def initialize(**)
      super
      @console = @console.with(sound_timer_rate: PLAYABLE_SNES_RATE) if VBlank::Testing.console == :snes
    end
  end

  # A tick is ten frames at 90 beats a minute and 4 ticks a beat, so ten passes in a row ask at
  # each frame of a tick. A game asks every 31 passes, one frame later in the tick each time.
  ASKS = Array.new(10) { |n| 5 + (n * 31) }

  private def score(ticks, plays: nil)
    notes = ticks.map { |at| Note.new(at: at, key: plays ? :C3 : :A5, length: 1) }
    Score.new(tempo: 90, ticks_per_beat: 4, plays_once: true, parts: [Part.new(plays: plays, notes: notes)])
  end

  # A game that plays effect +name+ on each pass of ASKS, and +under+ a few passes before it.
  private def program(effects, name, sound:, under: nil)
    builder = AtPlayableRate.new(options: VBlank::Cartridge::Options.new(console: game_console))
    rate = builder.console.sound_timer_rate
    builder.instance_eval do
      screen :bitmap
      enable_sound
      case sound
      when :old then legacy_sound
      when :timer then sound_driver
      else sound_driver interrupts_per_second: rate
      end
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        ASKS.each do |ask|
          sfx.play under if under && pass == ask - 3
          sfx.play name if pass == ask
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # How many frames each sounding of the first note of effect +name+ lasted.
  private def first_note_lengths(program, name)
    player = game_player
    heard = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each do |kind, who, frequency|
        heard << [frame, frequency] if kind == :note && who == :"sfx.#{name}"
      end
      logged = player.audio.size
    end
    player.run(program, frames: 340)
    heard.each_cons(2).filter_map { |(from, sounding), (to, after)| to - from if sounding.positive? && after.zero? }
  end

  def test_the_note_of_a_one_note_effect_lasts_the_same_at_each_moment_of_asking
    effects = { one: score([0]) }
    old = first_note_lengths(program(effects, :one, sound: :old), :one)
    timer = first_note_lengths(program(effects, :one, sound: :timer), :one)

    assert_equal Array.new(ASKS.size, 10), old
    assert_equal old, timer
  end

  def test_the_note_lasts_as_long_in_a_game_that_names_its_rate
    effects = { one: score([0]) }
    named = first_note_lengths(program(effects, :one, sound: :named_rate), :one)

    assert_equal Array.new(ASKS.size, 10), named
  end

  def test_an_effect_asked_for_while_another_plays_holds_its_first_note_as_long
    effects = { long: score([0, 2, 4]), one: score([0], plays: :noise) }
    old = first_note_lengths(program(effects, :one, sound: :old, under: :long), :one)
    timer = first_note_lengths(program(effects, :one, sound: :timer, under: :long), :one)

    assert_equal Array.new(ASKS.size, 10), old
    assert_equal old, timer
  end
end
