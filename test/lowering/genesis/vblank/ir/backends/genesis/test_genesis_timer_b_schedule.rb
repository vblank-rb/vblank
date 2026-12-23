# frozen_string_literal: true

require "test_helper"

# The reload numbers that make the FM chip's Timer B run out a little after each of a sound driver's
# wakes
# (Genesis::TimerBSchedule): never before the wake, never a whole tick after it, however many wakes
# go by.
class TestGenesisTimerBSchedule < Minitest::Test
  Schedule = VBlank::IR::Backends::Genesis::TimerBSchedule

  # One tick of Timer B: 16 samples of the FM chip, each 144 cycles of its clock, which is a seventh
  # of the
  # master clock the console counts in (the YM2612 notes at plutiedev.com and the Sega Mega Drive
  # hardware
  # manual's "Sound" chapter): 16 * 144 * 7.
  TICK = 16 * 144 * 7
  MASTER_CLOCK = 53_693_175
  WAKES = 100_000

  def assert_every_overflow_just_after_its_wake(schedule)
    count = 0
    schedule.overflows.take(WAKES).each do |overflow|
      wake = schedule.first_wake + ((overflow.wake - 1) * schedule.period)
      assert_operator overflow.at, :>=, wake, "wake #{overflow.wake} was early"
      assert_operator overflow.at, :<, wake + TICK, "wake #{overflow.wake} was a tick late or more"
      count += 1
    end
    assert_equal WAKES, count
  end

  def test_a_rate_that_is_a_whole_number_of_ticks_reloads_the_same_count_every_time
    [1, 3, 5, 100, 256].each do |ticks|
      schedule = Schedule.new(period: ticks * TICK, first_wake: ticks * TICK)
      assert_every_overflow_just_after_its_wake(schedule)
      assert_equal [ticks], schedule.overflows.take(WAKES).map(&:ticks).uniq
      assert_equal ticks, schedule.constant_ticks
    end
  end

  def test_sixty_wakes_a_second
    schedule = Schedule.new(period: Rational(MASTER_CLOCK, 60), first_wake: Rational(MASTER_CLOCK, 60))
    assert_every_overflow_just_after_its_wake(schedule)
    assert_equal [55, 56], schedule.overflows.take(WAKES).map(&:ticks).uniq.sort
    assert_nil schedule.constant_ticks
  end

  def test_an_odd_rational_rate
    schedule = Schedule.new(period: Rational(MASTER_CLOCK * 3, 97), first_wake: Rational(MASTER_CLOCK * 3, 97))
    assert_every_overflow_just_after_its_wake(schedule)
  end

  def test_a_rate_a_little_over_a_whole_tick_never_runs_a_wake_behind
    schedule = Schedule.new(period: (7 * TICK) + 1, first_wake: (7 * TICK) + 1)
    assert_every_overflow_just_after_its_wake(schedule)
  end

  def test_the_first_count_is_cut_to_reach_the_first_wake_from_where_the_timer_starts
    schedule = Schedule.new(period: 10 * TICK, first_wake: (3 * TICK) + 500, started_at: 100)
    first = schedule.overflows.first
    assert_equal 4, first.ticks
    assert_equal 100 + (4 * TICK), first.at
    assert_every_overflow_just_after_its_wake(schedule)
  end

  def test_the_chip_is_loaded_with_256_less_the_count
    assert_equal 251, Schedule.register_value(5)
    assert_equal 0, Schedule.register_value(256)
    assert_equal 255, Schedule.register_value(1)
  end

  def test_a_rate_faster_than_one_tick_is_refused_in_plain_words
    error = assert_raises(VBlank::BuildError) { Schedule.new(period: TICK - 1, first_wake: TICK) }
    assert_match(/too fast/, error.message)
  end

  def test_a_rate_slower_than_256_ticks_is_refused_in_plain_words
    error = assert_raises(VBlank::BuildError) { Schedule.new(period: (256 * TICK) + 1, first_wake: TICK) }
    assert_match(/too slow/, error.message)
  end

  def test_a_first_wake_the_timer_cannot_reach_is_refused
    assert_raises(VBlank::BuildError) { Schedule.new(period: 5 * TICK, first_wake: 50, started_at: 100) }
    assert_raises(VBlank::BuildError) { Schedule.new(period: 5 * TICK, first_wake: 257 * TICK) }
  end

  # The period a plan holds is counted as the 68000's wakes count it: in whole units of a line.
  def test_a_plan_gives_the_period_in_whole_units_of_a_line
    plan = VBlank::IR::Backends::SoundWakePlan::Plan.new(
      wake: Rational(500, 3), first: Rational(10), units: 3, song_steps: [], effect_step: 0, on_song_tempo: false,
      count_at_song_start: nil, starts_on_tick: false, silent_stops_ticks: false, keeps_last_request: false,
      effects_at_once: nil, shape_step: nil, slides: false
    )
    schedule = Schedule.for_plan(plan, cycles_a_line: 3420, cycles_a_frame: 896_040)
    assert_equal 500 * 3420 / 3, schedule.period
    assert_equal 896_040 + (10 * 3420), schedule.first_wake
  end
end
