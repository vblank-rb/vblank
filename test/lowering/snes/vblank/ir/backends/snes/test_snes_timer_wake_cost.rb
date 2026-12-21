# frozen_string_literal: true

require "test_helper"

# What a wake of the Super Nintendo's sound program may cost on a game whose sound driver names a timer
# (SNES::EffectWakeCost): held to one tick of that timer, and not to the blank clock's 149 samples. The original's
# sound program did its work in the tick of the request and finished before the next, so the sum fits the tick.
# Cycles are the SPC700's. The terms the tests name are measured in bsnes (test_snes_sound_program_cost.rb) except
# ASK_WEIGHED, which is counted by hand.
class TestSNESTimerWakeCost < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Cost = SNES::EffectWakeCost
  Score = VBlank::Audio::Score

  private def one(key, **settings)
    Score.new(tempo: 30, ticks_per_beat: 24, length: 12, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])
  end

  private def effects_named(grouped: false)
    return { low: one(:C4, group: :pair, priority: 1), high: one(:G5, group: :pair, priority: 2), free: one(:E5) } if grouped

    { low: one(:C4), high: one(:G5), free: one(:E5) }
  end

  # +driver+ is the settings of `sound_driver`; nil writes none, which keeps the blank clock.
  private def game(driver = nil, effects: effects_named, rows: false)
    VBlank.game("TIMER COST", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(**driver) if driver
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :low if count == 3
        list.play :high, sent_after_rows: 40 if rows && count == 4
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # A timer count is 128 cycles, so a tick is the divider's counts of them, and that is what the wake is held to.
  def test_a_wake_is_held_to_the_ticks_period_of_the_timer
    cost = Cost.from_program(game({ interrupts_per_second: Rational(8000, 96) }))

    assert_equal 96 * 128, cost.tick_cycles
    assert_predicate cost, :fits?
    assert_operator cost.wake, :<, cost.tick_cycles - Cost::WAKE_MARGIN
  end

  # A game on the blank clock is held as before.
  def test_a_game_on_no_timer_has_no_tick_and_keeps_the_blank_clocks_sums
    cost = Cost.from_program(game)

    assert_nil cost.tick_cycles
    assert_equal cost.wake <= Cost::WAKE_CYCLES && cost.key_on <= Cost::KEY_ON_CYCLES, cost.fits?
  end

  # A timer that ticks faster than the wake can end does not fit, and the build is refused (test_snes_sound_program_refused.rb).
  def test_a_tick_shorter_than_the_dearest_wake_does_not_fit
    fast = game({ interrupts_per_second: Rational(8000, 8) }) # 1000 ticks a second, 1024 cycles each
    cost = Cost.from_program(fast)

    assert_operator cost.wake, :>, cost.tick_cycles - Cost::WAKE_MARGIN
    refute_predicate cost, :fits?
    error = assert_raises(VBlank::BuildError) { SNES.new.build(fast) }

    assert_match(/#{cost.wake} cycles/, error.message)
  end

  # Each place that asks at a row can be a turn of asks of its own before one wake, up to as many as the console holds
  # (Runtime::SoundRows.held_most).
  def test_a_game_with_a_request_at_a_row_adds_a_turn_of_asks_for_each_the_console_holds
    plain = Cost.from_program(game({ interrupts_per_second: Rational(8000, 96) }))
    rowed = Cost.from_program(game({ interrupts_per_second: Rational(8000, 96) }, rows: true))

    assert_equal SNES::Runtime::SoundRows.held_most(1) * Cost::KEY_TURN, rowed.key_on - plain.key_on
  end

  # A driver that keeps the last request and starts effects on the next tick weighs a staged ask of an effect in a group at
  # the wake that closes it.
  def test_a_staged_ask_of_an_effect_in_a_group_adds_the_weighing_to_the_wake
    driver = { interrupts_per_second: Rational(8000, 96), keeps_last_request: true, effects_start: :on_next_tick }
    program = game(driver, effects: effects_named(grouped: true))
    clock = SNES::Runtime::SoundProgram.timer_clock(program)

    with = Cost.from_program(program)
    without = Cost.from_program(program, timer: clock.with(starts_on_tick: false))

    assert_equal Cost::ASK_WEIGHED, with.key_on - without.key_on
  end
end
