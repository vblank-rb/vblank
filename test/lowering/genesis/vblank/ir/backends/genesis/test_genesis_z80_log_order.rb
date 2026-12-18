# frozen_string_literal: true

require "test_helper"

# Genesis::Z80WakeOrder.for_log holds a run's Z80 log to the interpreter's wake moments and to its
# blanks. The logs here are made by hand, so each failure is the one named: the checked run's own
# log (test_genesis_z80_checked_run.rb) is what the cartridge made.
class TestGenesisZ80LogOrder < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Order = Genesis::Z80WakeOrder
  Arrival = Order::Arrival
  Log = Genesis::HeadlessRun::Z80Log
  Driver = Genesis::Runtime::ClockDriver

  TICK = Genesis::TimerBSchedule::TICK_CYCLES
  SAMPLE = Driver::CHIP_SAMPLE_CYCLES

  # Four wakes six and a half ticks apart.
  MOMENTS = [100_000, 100_000 + (13 * TICK / 2), 100_000 + (13 * TICK), 100_000 + (39 * TICK / 2)].freeze

  # Where the timer runs out for each wake when the first is 300 after its moment: the plan's rate
  # from
  # it, the first taken to be as early as the prescaler can make it (Driver::FIRST_EARLY_CYCLES).
  # The
  # run ends with the overflow of a fifth wake, which the run cut off.
  private def overflows_for(moments, first: moments.first + 300)
    moments.map { |moment| first + ((((moment - moments.first) + Driver::FIRST_EARLY_CYCLES) / TICK.to_r).ceil * TICK) }
           .tap { |overflows| overflows[0] = first }
           .then { |overflows| overflows + [overflows.last + (7 * TICK)] }
  end

  private def log_of(overflows: overflows_for(MOMENTS), skipping: [], extra: [], missed: 0)
    arrivals = overflows.each_with_index.flat_map do |overflow, at|
      next [] if skipping.include?(at)

      [Arrival.new(:wake, overflow + 50), Arrival.new(:wake_returns, overflow + 450)]
    end
    Log.new(arrivals: (arrivals + extra).sort_by(&:cycle), overflows: overflows, records_missed: missed)
  end

  private def difference(log, moments: MOMENTS, blanks: [])
    Order.for_log(log, wake_moments: moments, blanks: blanks).difference
  end

  def test_a_log_that_follows_the_interpreters_moments_has_no_difference
    assert_nil difference(log_of)
  end

  # Only the first overflow is held to its moment, and the prescaler lets it be 15 samples early: 15
  # early is allowed and one cycle more is named (the rest are held to the rate from the first).
  def test_the_first_overflow_fifteen_samples_early_is_allowed_and_a_cycle_more_is_named
    shifted = ->(by) { MOMENTS.map { |moment| moment + by } }

    assert_nil difference(log_of, moments: shifted.(Driver::FIRST_EARLY_CYCLES + 300))
    assert_match(/the timer ran out for wake 1 .*before its moment/, difference(log_of, moments: shifted.(Driver::FIRST_EARLY_CYCLES + 301)))
    assert_equal 15 * SAMPLE, Driver::FIRST_EARLY_CYCLES
  end

  def test_the_first_overflow_a_tick_and_the_start_late_allowance_after_its_moment_is_named
    allowed = MOMENTS.first + TICK + Driver::START_LATE_CYCLES
    late = overflows_for(MOMENTS, first: allowed - 1)
    too_late = overflows_for(MOMENTS, first: allowed)

    assert_nil difference(log_of(overflows: late))
    assert_match(/the timer ran out for wake 1 .*after its moment/, difference(log_of(overflows: too_late)))
  end

  def test_a_later_overflow_a_sample_off_the_rate_is_named
    overflows = overflows_for(MOMENTS)
    overflows[2] -= SAMPLE
    found = difference(log_of(overflows: overflows))

    assert_match(/the timer ran out for wake 3 .*puts it at clock #{overflows_for(MOMENTS)[2]}/, found)
  end

  def test_a_count_a_tick_too_long_is_named
    overflows = overflows_for(MOMENTS)
    overflows[1] += TICK
    found = difference(log_of(overflows: overflows))

    assert_match(/the timer ran out for wake 2 .*#{TICK} off/o, found)
  end

  def test_a_run_cut_short_before_a_wake_is_entered_is_named
    found = difference(log_of(skipping: [3, 4]))

    assert_match(/wake 4 .*was never entered/, found)
  end

  def test_a_run_whose_log_dropped_records_is_not_read
    assert_match(/dropped 5 records/, difference(log_of(missed: 5)))
  end

  # A program that does no work for a blank has none to hold; one that does is held to its blanks.
  def test_blank_work_is_held_to_the_blanks_only_where_the_program_does_blank_work
    blanks = [Order::Blank.new(150_000, 150_100)]
    no_work = log_of
    stray_work = log_of(extra: [Arrival.new(:blank_work, 140_000), Arrival.new(:blank_work_returns, 140_300)])

    assert_nil difference(no_work, blanks: blanks)
    assert_match(/blank work for blank 1 .*before the blank's arrival/, difference(stray_work, blanks: blanks))
  end
end
