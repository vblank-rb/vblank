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
  # from it, counting the first to have fallen +remainder+ cycles past its moment. The run ends
  # with the overflow of a fifth wake, which the run cut off.
  private def overflows_for(moments, first: moments.first + 300)
    remainder = first - moments.first
    moments.map { |moment| first + ((((moment - moments.first) - remainder) / TICK.to_r).ceil * TICK) }
           .tap { |overflows| overflows[0] = first }
           .then { |overflows| overflows + [overflows.last + (7 * TICK)] }
  end

  private def log_of(overflows: overflows_for(MOMENTS), skipping: [], extra: [], missed: 0, remainder: overflows.first - MOMENTS.first)
    arrivals = overflows.each_with_index.flat_map do |overflow, at|
      next [] if skipping.include?(at)

      [Arrival.new(:wake, overflow + 50), Arrival.new(:wake_returns, overflow + 450)]
    end
    start = Genesis::HeadlessRun::Z80Start.new(counter_byte: 0, loop_ticks: 0, first_ticks: 0, waited: 0, first_remainder: remainder)
    Log.new(arrivals: (arrivals + extra).sort_by(&:cycle), overflows: overflows, records_missed: missed, start: start)
  end

  private def difference(log, moments: MOMENTS, blanks: [])
    Order.for_log(log, wake_moments: moments, blanks: blanks).difference
  end

  def test_a_log_that_follows_the_interpreters_moments_has_no_difference
    assert_nil difference(log_of)
  end

  # The first overflow is held to its moment like any other: at it is allowed and a cycle before is
  # named.
  def test_the_first_overflow_a_cycle_before_its_moment_is_named
    shifted = ->(by) { MOMENTS.map { |moment| moment + by } }

    assert_nil difference(log_of, moments: shifted.(300))
    assert_match(/the timer ran out for wake 1 .*1 before its moment/, difference(log_of, moments: shifted.(301)))
  end

  def test_the_first_overflow_a_tick_and_the_start_late_allowance_after_its_moment_is_named
    allowed = MOMENTS.first + TICK + Driver::START_LATE_CYCLES
    late = overflows_for(MOMENTS, first: allowed - 1)
    too_late = overflows_for(MOMENTS, first: allowed)

    assert_nil difference(log_of(overflows: late))
    assert_match(/the timer ran out for wake 1 .*after its moment/, difference(log_of(overflows: too_late)))
  end

  # The allowance is the spread of the 68000's arrival at the blank, not all of it: the 788 cycles
  # the chip takes to raise the interrupt and the exception's 44 cycles come every time, and are
  # counted.
  def test_the_start_late_allowance_leaves_out_the_arrivals_fixed_part
    wide = MOMENTS.first + TICK + Driver::START_LATE_CYCLES + Driver::ARRIVAL_FIXED_CYCLES - 1

    assert_match(/the timer ran out for wake 1 .*after its moment/, difference(log_of(overflows: overflows_for(MOMENTS, first: wide))))
    assert_equal Driver::ARRIVAL_FIXED_CYCLES + Driver::ARRIVAL_SPREAD_CYCLES, Driver::ARRIVAL_AFTER_EDGE_MOST_CYCLES
  end

  # Every overflow, not the first alone: one a tick late with the rest in step names the wake.
  def test_a_later_overflow_a_whole_tick_late_is_named_by_its_own_moment
    overflows = overflows_for(MOMENTS).each_with_index.map { |overflow, at| at.zero? ? overflow : overflow + TICK }
    found = difference(log_of(overflows: overflows, remainder: 300))

    assert_match(/the timer ran out for wake 2 .*after its moment/, found)
  end

  def test_a_later_overflow_a_sample_off_the_rate_is_named
    overflows = overflows_for(MOMENTS)
    overflows[2] += SAMPLE
    found = difference(log_of(overflows: overflows))

    assert_match(/the timer ran out for wake 3 .*puts it at clock #{overflows_for(MOMENTS)[2]}/, found)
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
