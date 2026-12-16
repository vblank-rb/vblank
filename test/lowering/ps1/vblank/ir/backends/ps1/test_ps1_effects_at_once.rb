# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` in a PlayStation program: an effect held back and then asked for
# where the game is, and what effects held back cost.
class TestPS1EffectsAtOnce < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  private def effect(length, priority: 0)
    Score.new(tempo: 125, ticks_per_beat: 24, length: length, plays_once: true, priority: priority,
              parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  # Room for one: the first effect sounds, the second is asked for and held back, and then asked
  # for again `this_frame: true`. A build refuses that on a timer
  # (Guardrails::Checks::EffectOnTimerThisFrame), so the tree is asked for it after it is made.
  private def held_then_this_frame
    effects = { e0: effect(12, priority: 1), e1: effect(3) }
    rate = WAKES
    program = program_of do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play 0 if count == 3
        list.play 1 if count == 5
        list.play 1 if count == 9
        count.store! count + 1
        wait_vblank
      end
    end
    program.walk.select { |node| node.kind == :play_sound_effect }.last.this_frame = true
    program
  end

  def test_a_held_effect_asked_for_this_frame_starts_at_once_and_only_once
    run = VBlank::IR::Backends::PS1::CheckedRun.new.run(held_then_this_frame, frames: 90)
    begun = run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }

    assert_equal %i[sfx.e0 sfx.e1], begun
  end

  WAITING = 12

  # One effect that sounds for the whole measurement, asked for with more that a cap of one holds
  # back for all of it, then a loop that counts as fast as it can in one pass that never ends, so
  # how far it counts is what the wakes left of each frame. With +ask_them+ false the game is the
  # same and never asks for the others.
  private def waiting_game(ask_them:)
    effects = { sounding: effect(30_000, priority: 9) }
    WAITING.times { |n| effects[:"w#{n}"] = effect(6, priority: n % 5) }
    asked = ask_them ? effects.keys.drop(1) : []
    rate = WAKES
    proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      fx = sound_effects :sfx, effects
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        fx.play :sounding if count == 2
        asked.each { |name| fx.play name if count == 6 }
        repeat(2_000_000_000) { busy += 1 } if count == 12
        count.store! count + 1
        wait_vblank
      end
    end
  end

  COUNTED_FRAMES = 240

  private def turns_counted(ask_them:)
    cartridge = VBlank.build("WAITING", console: :ps1, out: nil, err: nil, &waiting_game(ask_them: ask_them))
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    reader.step(60)
    from = reader.var(:busy)
    reader.step(COUNTED_FRAMES)
    reader.var(:busy) - from
  ensure
    reader&.close
  end

  # Sony's sound library looks at each of its voices on every tick and passes a quiet one over with
  # a test (libsnd's SsSeqCalledTbyT, Run-Time Library Reference). An effect held back is to be
  # passed over as cheaply, so the cap is looked at only on a wake where an effect was asked for or
  # ended: the budget is a few loads and tests an effect a wake, over what the same effect costs
  # never asked for.
  MOST_CYCLES_A_WAITING_EFFECT = 40

  def test_an_effect_held_back_costs_a_wake_next_to_nothing
    console = VBlank::Console.described(:ps1)
    idle = turns_counted(ask_them: false)
    waiting = turns_counted(ask_them: true)

    assert_operator idle, :>, 0
    cycles = COUNTED_FRAMES * console.cycles_a_frame
    wakes = cycles * WAKES / console.cycles_a_second
    an_effect = (idle - waiting).fdiv(idle) * cycles / wakes / WAITING

    assert_operator an_effect, :<=, MOST_CYCLES_A_WAITING_EFFECT
  end
end
