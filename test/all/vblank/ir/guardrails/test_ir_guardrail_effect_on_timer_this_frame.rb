# frozen_string_literal: true

require "test_helper"

# A sound effect on a timer starts on the timer's next tick, so a tree that asks one to start where
# it is asked (`this_frame: true`) is refused, however the tree was made.
class TestEffectOnTimerThisFrameGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::EffectOnTimerThisFrame

  private def game(this_frame:, timer_rate: Rational(50), interrupt_rate: nil)
    program(song(:"sfx.a", total_frames: 4, events: [[0, 880]], timer_rate: timer_rate, interrupt_rate: interrupt_rate),
            sound_effect_list(:sfx, [:"sfx.a"]),
            play_sound_effect(:sfx, which: 0, this_frame: this_frame))
  end

  def test_an_effect_on_a_timer_started_this_frame_stops_the_build
    findings = Check.new.detect(game(this_frame: true))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/this_frame: true/, findings.first.message)
    refute_match(/timer|interrupts_per_second/, findings.first.message)
  end

  def test_a_console_that_stamps_the_call_takes_the_effect_on_a_sound_drivers_timer
    made = game(this_frame: true, interrupt_rate: Rational(240)).tap { |program| program.console = :ps1 }

    assert_empty Check.new.detect(made)
  end

  def test_a_tick_with_no_sound_drivers_timer_is_refused_on_that_console_too
    assert_equal 1, Check.new.detect(game(this_frame: true).tap { |made| made.console = :ps1 }).length
  end

  def test_an_effect_on_a_timer_started_at_its_tick_is_quiet
    assert_empty Check.new.detect(game(this_frame: false))
  end

  def test_an_effect_counted_in_frames_started_this_frame_is_quiet
    assert_empty Check.new.detect(game(this_frame: true, timer_rate: nil))
  end
end
