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

  TICK = Genesis::TimerBSchedule::TICK_CYCLES
  SAMPLE = Genesis::Runtime::ClockDriver::CHIP_SAMPLE_CYCLES

  # Four wakes about two ticks apart; each overflow 300 after its moment, each wake entered 50 after
  # its overflow and left 400 later. The run ends with the overflow of a fifth, which the run cut
  # off.
  MOMENTS = [100_000, 132_000, 164_000, 196_000].freeze

  private def log_of(overflows: MOMENTS.map { |moment| moment + 300 } + [228_300], skipping: [], extra: [], missed: 0)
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

  # Every moment a chip sample later than the interpreter's: the overflows are before them.
  def test_every_moment_a_sample_late_is_named
    found = difference(log_of(overflows: MOMENTS.map { |moment| moment - SAMPLE + 300 } + [228_300 - SAMPLE]))

    assert_match(/the timer ran out for wake 1 .*before its moment/, found)
  end

  # Each overflow a tick and the allowance after its moment: a count a tick too long.
  def test_every_overflow_a_whole_tick_and_a_sample_after_its_moment_is_named
    late = Genesis::Runtime::ClockDriver::LATE_BY_UP_TO + TICK
    found = difference(log_of(overflows: MOMENTS.map { |moment| moment + late } + [228_300 + late]))

    assert_match(/a whole tick \(16128\) or more/, found)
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
