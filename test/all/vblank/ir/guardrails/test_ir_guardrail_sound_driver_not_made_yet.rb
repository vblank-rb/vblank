# frozen_string_literal: true

require "test_helper"

# A sound driver's habit no build makes yet is refused by name, on every console, and a request at a row in
# a game whose driver has no wakes is refused, rather than either playing other beats than the interpreter.
# Sound on the driver's timer is one: only the interpreter plays it on its exact moments yet.
class TestSoundDriverNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::SoundDriverNotMadeYet
  Rows = VBlank::IR::Guardrails::Checks::RowWithoutWakes

  private def game(console, starts_on_tick: false, rows: nil, timer_rate: Rational(50), interrupt_rate: Rational(250, 3))
    effect = song(:"sfx.a", total_frames: 4, events: [[0, 880]], timer_rate: timer_rate, interrupt_rate: interrupt_rate,
                            starts_on_tick: starts_on_tick)
    program(effect, sound_effect_list(:sfx, [:"sfx.a"]), play_sound_effect(:sfx, which: 0, sent_after_rows: rows)).tap do |made|
      made.console = console
    end
  end

  private def messages(program) = Check.new.detect(program).map(&:message)

  def test_sound_on_the_drivers_timer_is_refused_on_every_console
    %i[gba gbc snes genesis ps1].each do |console|
      findings = Check.new.detect(game(console))

      assert_equal 1, findings.length, console
      assert findings.first.error?
      assert_match(/a timer \(`interrupts_per_second:`\)/, findings.first.message)
    end
  end

  def test_an_effect_on_a_timer_of_its_own_is_refused
    assert_match(/on_timer/, messages(game(:snes, interrupt_rate: nil)).first)
  end

  def test_each_habit_is_refused_by_name
    assert_match(/on_next_tick/, messages(game(:snes, starts_on_tick: true)).join("\n"))
    assert_match(/sent_after_rows/, messages(game(:snes, rows: 30)).join("\n"))
  end

  def test_a_game_naming_no_timer_is_quiet
    assert_empty Check.new.detect(game(:gba, timer_rate: nil, interrupt_rate: nil))
  end

  def test_a_row_with_no_wakes_is_refused
    findings = Rows.new.detect(game(:gba, rows: 30, interrupt_rate: nil))

    assert_equal 1, findings.length
    assert_match(/interrupts_per_second/, findings.first.message)
    assert_empty Rows.new.detect(game(:gba, rows: 30))
  end
end
