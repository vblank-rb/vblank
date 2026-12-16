# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` on the interpreter (Reference::Player#timer_wake): the most sound effects of no group
# running at once. An effect asked while that many run waits, and starts on the first wake after one ends, highest rank first.
# The default is no limit.
class TestSoundDriverEffectsAtOnceInterpreter < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  # +count+ effects of no group, e0 the lowest rank and each next one a rank higher, all asked in one pass.
  private def program(count, limit)
    effects = count.times.to_h { |number| [:"e#{number}", noise_effect(priority: number)] }
    played(effects, limit, { 3 => effects.keys })
  end

  private def noise_effect(priority: 0, group: nil)
    Score.new(tempo: 125, length: 3, plays_once: true, priority: priority, group: group,
              parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
  end

  # A game playing +effects+ (name to score), +asks+ the names asked on each pass, by pass number.
  private def played(effects, limit, asks)
    driver = limit ? { interrupts_per_second: WAKES, effects_at_once: limit } : { interrupts_per_second: WAKES }
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      fx = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        asks.each { |pass, names| names.each { |name| fx.play name } if count == pass }
        count.store! count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # The effects that began, by the number of the timer wake they began on.
  private def starts_by_wake(program)
    player = Reference.new.run(program, frames: 40)
    player.timed_audio.select { |timed| timed.entry.first == :sound_effect }
          .group_by { |timed| timed.wake.number }.transform_values { |timed| timed.map { |one| one.entry.last } }
  end

  Reference = VBlank::IR::Backends::Reference

  def test_effects_asked_while_the_limit_runs_wait_for_one_to_end_highest_rank_first
    started = starts_by_wake(program(5, 2))
    wakes = started.keys

    assert_equal %i[sfx.e4 sfx.e3], started.values.first, "the highest rank first"
    assert_equal %i[sfx.e4 sfx.e3 sfx.e2 sfx.e1 sfx.e0], started.values.flatten, "every effect starts, by rank"
    assert_operator wakes[1] - wakes[0], :>, 1, "the next ones wait for an effect to end, not for the next wake"
    assert_equal 2, started.values.first.size
  end

  def test_with_no_limit_every_effect_asked_starts_on_one_wake
    started = starts_by_wake(program(5, nil))

    assert_equal [5], started.values.map(&:size)
  end

  def test_a_limit_the_effects_do_not_reach_changes_nothing
    assert_equal starts_by_wake(program(5, nil)), starts_by_wake(program(5, 5))
  end

  # An effect lasts three ticks of the effects' 50 a second, five wakes of the timer's 83 and a third a second. Asked in the pass
  # whose wake is 6, the first two start there and end on the wake 11. The room is counted at the wake's mark, before the walk,
  # so wake 11 still has them running and the held ones start on 12.
  def test_a_held_effect_starts_on_the_wake_after_the_one_that_ended_the_running_effects
    assert_equal [6, 12, 18], starts_by_wake(program(5, 2)).keys
  end

  def test_an_effect_asked_again_while_it_runs_starts_over_and_takes_no_room
    effects = { e0: noise_effect(priority: 0), e1: noise_effect(priority: 1) }
    started = starts_by_wake(played(effects, 1, { 3 => %i[e0], 4 => %i[e0 e1] }))

    assert_equal [%i[sfx.e0], %i[sfx.e0]], started.values.first(2), "e0 starts again at once, though the limit is one"
    assert_equal %i[sfx.e1], started.values.last, "and e1 waits for it"
    assert_operator started.keys.last - started.keys[1], :>, 1
  end

  def test_an_effect_of_a_group_is_never_held
    effects = { e0: noise_effect(priority: 0), e1: noise_effect(priority: 1), g: noise_effect(group: :voice) }
    started = starts_by_wake(played(effects, 1, { 3 => %i[e0 e1 g] }))

    assert_equal %i[sfx.e1 sfx.g], started.values.first.sort, "the free one by rank and the group's effect on the same wake"
    assert_equal %i[sfx.e0], started.values.last, "the lower free one waits"
  end

  # A build refuses `this_frame: true` on a timer (Guardrails::Checks::EffectOnTimerThisFrame), so
  # the tree is asked for it after it is made. The interpreter still says what such a tree does.
  def test_a_held_effect_asked_for_this_frame_starts_at_once_and_only_once
    long = Score.new(tempo: 125, length: 12, plays_once: true, priority: 1,
                     parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
    effects = { e0: long, e1: noise_effect(priority: 0) }
    program = played(effects, 1, { 3 => %i[e0], 5 => %i[e1], 9 => %i[e1] })
    program.walk.select { |node| node.kind == :play_sound_effect }.last.this_frame = true
    started = starts_by_wake(program).values.flatten

    assert_equal %i[sfx.e0 sfx.e1], started
  end

  def test_a_limit_of_nought_or_a_fraction_is_refused
    [0, 1.5, -1].each do |bad|
      error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: WAKES, effects_at_once: bad) }

      assert_match(/effects_at_once/, error.message)
    end
  end

  def test_a_limit_needs_the_timer
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(effects_at_once: 2) }

    assert_match(/interrupts_per_second/, error.message)
  end
end
