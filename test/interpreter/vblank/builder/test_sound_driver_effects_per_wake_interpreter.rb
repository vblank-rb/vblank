# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_per_wake:` on the interpreter (Reference::Player#timer_wake): the most sound effects of no group that
# begin on one wake of the driver's timer. Effects asked beyond it wait and are weighed again on the next wake, highest rank
# first, as a driver that takes one request at a time does. The default is no limit.
class TestSoundDriverEffectsPerWakeInterpreter < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  # +count+ effects of no group, e0 the lowest rank and each next one a rank higher unless +equal+, all asked in one pass.
  private def program(count, limit, equal: false)
    effects = count.times.to_h do |number|
      score = Score.new(tempo: 125, length: 3, plays_once: true, priority: equal ? nil : number,
                        parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
      [:"e#{number}", score]
    end
    driver = limit ? { interrupts_per_second: WAKES, effects_per_wake: limit } : { interrupts_per_second: WAKES }
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      fx = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        effects.each_key { |name| fx.play name } if count == 3
        count.store! count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # The effects that began, by the number of the timer wake they began on.
  private def starts_by_wake(program)
    player = Reference.new.run(program, frames: 12)
    player.timed_audio.select { |timed| timed.entry.first == :sound_effect }
          .group_by { |timed| timed.wake.number }.transform_values { |timed| timed.map { |one| one.entry.last } }
  end

  Reference = VBlank::IR::Backends::Reference

  def test_effects_asked_past_the_limit_start_on_the_next_wakes_highest_rank_first
    started = starts_by_wake(program(5, 2))

    assert_equal [2, 2, 1], started.values.map(&:size), "two a wake, then the last one"
    assert_equal %i[sfx.e4 sfx.e3], started.values.first, "the highest rank first"
    assert_equal %i[sfx.e2 sfx.e1], started.values[1]
    assert_equal [:"sfx.e0"], started.values.last
    assert_equal started.keys, started.keys.min.step(by: 1).take(3), "on consecutive wakes"
  end

  def test_with_no_limit_every_effect_asked_starts_on_one_wake
    started = starts_by_wake(program(5, nil))

    assert_equal [5], started.values.map(&:size)
  end

  def test_a_limit_the_effects_do_not_reach_changes_nothing
    assert_equal starts_by_wake(program(5, nil)), starts_by_wake(program(5, 5))
  end

  def test_a_limit_of_nought_or_a_fraction_is_refused
    [0, 1.5, -1].each do |bad|
      error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: WAKES, effects_per_wake: bad) }

      assert_match(/effects_per_wake/, error.message)
    end
  end

  def test_a_limit_needs_the_timer
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(effects_per_wake: 2) }

    assert_match(/interrupts_per_second/, error.message)
  end
end
