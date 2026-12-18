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
  # A driver that wakes every other frame (30 a second), already on the timer: a second change to
  # the timer is heard by the first wake after the blank that ends its pass, and that wake is up to
  # a frame later than the blank. The wakes after it are still a delay after the blank it was sent
  # for, not a delay after the wake that heard it.
  private def slow_driver_program(clock_on)
    SoundMomentsGame.program(console: :gbc, driver: { interrupts_per_second: 30 }, song_on: { 0 => nil },
                             tune: SoundMomentsGame.tune(ticks_per_beat: 12), chime: slow_chime, clock_on: clock_on)
  end

  # The chime's ticks, 25 a second, are fewer than the driver's wakes.
  private def slow_chime
    notes = [0, 2].map { |at| SoundMomentsGame::Score::Note.new(at: at, key: :A5, length: 1) }
    SoundMomentsGame::Score.new(tempo: 125, ticks_per_beat: 12, length: 3, plays_once: true,
                                parts: [SoundMomentsGame::Score::Part.new(plays: :noise, notes: notes)])
  end

  def test_a_change_to_the_timer_while_on_the_timer_heard_a_frame_after_its_blank_plays_as_the_interpreter_does
    [20, 21, 22, 23].each do |pass|
      clocks = { 10 => [:timer, { first_wake_after: Rational(1, 24) }],
                 pass => [:timer, { first_wake_after: Rational(1, 12) }] }
      run = GBC::CheckedRun.new.run(slow_driver_program(clocks), frames: 70)

      assert_operator run.sound_entries_made.size, :>, 10, "pass #{pass}"
    end
  end
  # A first wake a second or more after the change: the counting of the wait must leave the blank's
  # interrupt in time, and the wait must not wrap the counter.
  def test_a_change_to_the_timer_with_a_first_wake_a_second_later_plays_as_the_interpreter_does
    run = GBC::CheckedRun.new.run(program(10 => [:timer, { first_wake_after: 1 }]), frames: 130)

    assert_operator run.sound_entries_made.size, :>, 20
  end

  def test_a_change_to_the_timer_with_a_first_wake_three_seconds_later_plays_as_the_interpreter_does
    run = GBC::CheckedRun.new.run(program(10 => [:timer, { first_wake_after: 3 }]), frames: 260)

    assert_operator run.sound_entries_made.size, :>, 20
  end
end
