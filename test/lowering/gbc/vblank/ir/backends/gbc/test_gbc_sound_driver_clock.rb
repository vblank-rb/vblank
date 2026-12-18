# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game that moves its sound driver's clock between the frame's pace and a timer
# (`sound_driver_clock`) plays on the Color as the interpreter plays it: the checked run holds
# every entry a wake made to that wake's moment (GBC::TimerWakeOrder), through the change to the
# timer, the timer's wakes, and the change back.
class TestGBCSoundDriverClock < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  RATE = Rational(4096, 68)
  FRAMES = 70

  # A timer set to TAC $FC and TMA $BC counts 4096 times a second and wakes every 68 counts
  # (Pan Docs, "Timer and Divider Registers"). The first wake after the switch is 195 counts on.
  FIRST_WAKE = Rational(195, 4096)

  private def program(clock_on)
    SoundMomentsGame.program(console: :gbc, driver: { interrupts_per_second: RATE }, song_on: { 0 => nil },
                             clock_on: clock_on)
  end

  private def played(clock_on) = GBC::CheckedRun.new.run(program(clock_on), frames: FRAMES)

  def test_a_switch_to_the_timer_and_back_plays_as_the_interpreter_does
    run = played(10 => [:timer, { first_wake_after: FIRST_WAKE }], 40 => [:frames, {}])

    assert_operator run.sound_entries_made.size, :>, 20
  end

  def test_a_switch_to_the_timer_that_stays_plays_as_the_interpreter_does
    run = played(10 => [:timer, { first_wake_after: FIRST_WAKE }])

    assert_operator run.sound_entries_made.size, :>, 20
  end

  def test_a_switch_to_the_timer_with_no_first_wake_named_plays_as_the_interpreter_does
    run = played(10 => [:timer, {}], 40 => [:frames, {}])

    assert_operator run.sound_entries_made.size, :>, 20
  end

  def test_two_switches_in_a_row_play_as_the_interpreter_does
    run = played(10 => [:timer, { first_wake_after: FIRST_WAKE }], 20 => [:frames, {}],
                 30 => [:timer, { first_wake_after: FIRST_WAKE }], 50 => [:frames, {}])

    assert_operator run.sound_entries_made.size, :>, 20
  end
end
