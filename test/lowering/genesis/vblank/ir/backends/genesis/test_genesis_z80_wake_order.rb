# frozen_string_literal: true

require "test_helper"

# Genesis::Z80WakeOrder holds each wake the sound program on the Z80 enters to the timer's own
# logged overflow, and the program's work for a blank to the order of the two processors. These
# schedules are made by hand: the real cartridge's arrivals come when the checked run reads them.
class TestGenesisZ80WakeOrder < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Order = Genesis::Z80WakeOrder
  Arrival = Order::Arrival
  Blank = Order::Blank

  TICK = Genesis::TimerBSchedule::TICK_CYCLES

  # Three wakes a little over six ticks apart, and one blank between the second and the third.
  MOMENTS = [100_000, 200_000, 300_000].freeze
  BLANK = Blank.new(250_000, 250_100)

  # The timer runs out a little after each moment, inside one tick, and the program enters each
  # wake soon after, working for 2000 cycles.
  OVERFLOWS = [105_000, 205_000, 305_000].freeze

  private def wake(entered, length = 2000)
    [Arrival.new(:wake, entered), Arrival.new(:wake_returns, entered + length)]
  end

  private def blank_work(begins, length = 1000)
    [Arrival.new(:blank_work, begins), Arrival.new(:blank_work_returns, begins + length)]
  end

  private def order(arrivals: nil, overflows: OVERFLOWS, moments: MOMENTS, blanks: [BLANK], **settings)
    arrivals ||= [*wake(105_300), *wake(205_300), *blank_work(250_300), *wake(305_300)]
    Order.new(moments: moments, overflows: overflows, arrivals: arrivals.sort_by(&:cycle), blanks: blanks, **settings)
  end

  def test_a_schedule_that_follows_every_rule_has_no_difference
    assert_nil order.difference
  end

  def test_a_wake_entered_before_its_overflow_is_named
    found = order(arrivals: [*wake(104_000), *wake(205_300), *blank_work(250_300), *wake(305_300)]).difference

    assert_match(/wake 1 .*entered at clock 104000, 1000 before the timer ran out for it \(clock 105000\)/, found)
  end

  def test_a_wake_entered_a_little_before_its_overflow_is_allowed_where_the_chip_runs_in_samples
    arrivals = [*wake(104_000), *wake(205_300), *blank_work(250_300), *wake(305_300)]

    assert_nil order(arrivals: arrivals, entered_early_by: 1008).difference
    assert_match(/wake 1 /, order(arrivals: arrivals, entered_early_by: 999).difference)
  end

  def test_a_wake_entered_after_the_next_overflow_is_named
    found = order(arrivals: [*wake(105_300), *wake(206_000), *blank_work(250_300), *wake(305_300)]).difference
    overflows = [105_000, 205_000, 205_500, 305_000]
    late = order(arrivals: [*wake(105_300), *wake(206_000), *blank_work(250_300), *wake(305_300)],
                 overflows: overflows, moments: [100_000, 200_000, 200_100, 300_000]).difference

    assert_nil found, "an overflow later in the log is what it is held to, and wake 2 is before wake 3's"
    assert_match(/wake 2 .*entered at clock 206000, 500 after the timer ran out again for wake 3 \(clock 205500\)/, late)
  end

  def test_an_overflow_before_its_moment_is_named
    found = order(overflows: [99_000, 205_000, 305_000]).difference

    assert_match(/timer ran out for wake 1 .*at clock 99000, 1000 before its moment/, found)
  end

  def test_an_overflow_a_whole_tick_after_its_moment_is_named
    late = 205_000 + TICK
    found = order(overflows: [105_000, 200_000 + TICK, 305_000],
                  arrivals: [*wake(105_300), *wake(late), *blank_work(250_300), *wake(305_300)]).difference

    assert_match(/timer ran out for wake 2 .*#{TICK} after its moment, which is a whole tick/o, found)
  end

  # The chip starts its timer on a sample of its own clock, which the program's write does not line
  # up with, so an overflow can be a sample later than the program's count puts it. A sample past a
  # whole tick is allowed where asked, and a wake a count too long (a whole tick later than that) is
  # still named.
  def test_an_overflow_a_sample_past_a_whole_tick_is_allowed_where_the_chip_runs_in_samples
    sample = 1008
    arrivals = ->(overflow) { [*wake(105_300), *wake(overflow + 300), *blank_work(250_300), *wake(305_300)] }
    just_in = 200_000 + TICK + sample - 1
    count_too_long = 200_000 + 2 * TICK

    assert_nil order(overflows: [105_000, just_in, 305_000], arrivals: arrivals.(just_in), late_by_up_to: sample).difference
    assert_match(/wake 2 .*which is a whole tick/,
                 order(overflows: [105_000, just_in + 1, 305_000], arrivals: arrivals.(just_in + 1), late_by_up_to: sample).difference)
    assert_match(/wake 2 .*which is a whole tick/,
                 order(overflows: [105_000, count_too_long, 305_000], arrivals: arrivals.(count_too_long), late_by_up_to: sample).difference)
  end

  # The allowance the clock driver is held to (Runtime::ClockDriver::LATE_BY_UP_TO): the nearest
  # wrong
  # starts and counts each fail it. A start a chip sample late moves every overflow a sample, so the
  # wake already at the end of its window goes out of it; a start a sample early puts the first
  # overflow before its moment; and a count a tick too long on a wake that landed early in its
  # window (past the allowance, so not a wake the allowance hides) is a whole tick later.
  def test_the_clock_drivers_allowance_names_a_start_a_sample_late_or_early_and_a_count_a_tick_long
    late_by = Genesis::Runtime::ClockDriver::LATE_BY_UP_TO
    sample = Genesis::Runtime::ClockDriver::CHIP_SAMPLE_CYCLES
    arrivals = ->(overflow) { [*wake(105_300), *wake(overflow + 300), *blank_work(250_300), *wake(305_300)] }
    at_window_end = 200_000 + TICK + late_by - 1
    early_in_window = 200_000 + late_by + 10
    check = ->(overflow) { order(overflows: [105_000, overflow, 305_000], arrivals: arrivals.(overflow), late_by_up_to: late_by).difference }

    assert_nil check.(at_window_end)
    assert_match(/wake 2 .*which is a whole tick/, check.(at_window_end + sample), "a start a sample late")
    assert_match(/wake 2 .*before its moment/, check.(200_000 - 1), "a start earlier than the count puts it")
    assert_match(/wake 2 .*which is a whole tick/, check.(early_in_window + TICK), "a count a tick too long")
  end

  # A batch of requests the 68000 put in the ring at clock 150_000 is taken in the first wake the
  # Z80
  # enters after it: here the second wake (205_300 to 207_300).
  def test_a_batch_is_taken_in_the_first_wake_entered_after_it_was_put_in
    taken = ->(at) { Arrival.new(:batch_taken, at) }
    arrivals = ->(*takes) { [*wake(105_300), *wake(205_300), *blank_work(250_300), *wake(305_300), *takes.map(&taken)] }
    check = ->(*takes) { order(arrivals: arrivals.(*takes), batches: [150_000]).difference }

    assert_nil check.(206_000)
    assert_match(/batch 1 \(put in the ring at clock 150000\) was taken at clock 306000, outside the first wake .*205300 to 207300/, check.(306_000))
    assert_match(/batch 1 .*taken at clock 105500, outside/, check.(105_500))
    assert_match(/batch 1 .*was not taken by the wake entered at clock 205300/, check.call)
    assert_nil order(arrivals: arrivals.(206_000), batches: [400_000]).difference, "put in after the last wake: nothing to hold it to"
  end

  def test_blank_work_before_an_earlier_wake_returned_is_named
    found = order(arrivals: [*wake(105_300), *wake(205_300), *blank_work(250_300), *wake(305_300)]
                              .reject { |a| a.kind == :wake_returns && a.cycle == 207_300 } +
                            [Arrival.new(:wake_returns, 250_600)]).difference

    assert_match(/blank work for blank 1 .*began at clock 250300, before wake 2 \(due at clock 200000\) had returned \(clock 250600\)/, found)
  end

  def test_blank_work_before_the_blanks_arrival_is_named
    found = order(arrivals: [*wake(105_300), *wake(205_300), *blank_work(250_000), *wake(305_300)]).difference

    assert_match(/blank work for blank 1 .*began at clock 250000, 100 before the blank's arrival \(clock 250100\)/, found)
  end

  def test_a_later_wake_entered_before_blank_work_is_named
    found = order(moments: [100_000, 200_000, 250_000], overflows: [105_000, 205_000, 250_050],
                  arrivals: [*wake(105_300), *wake(205_300), *wake(250_060), *blank_work(250_300)]).difference

    assert_match(/wake 3 .*entered at clock 250060, 240 before the blank work for blank 1 .*began/, found)
  end

  def test_a_key_write_outside_every_span_is_named
    found = order.key_write_difference([[:fm, 0x28, 0xF0, 150_000]])

    assert_match(/note of the FM chip .* at clock 150000 \(value \$F0\), outside every wake and every blank work/, found)
  end

  def test_a_psg_volume_latch_outside_every_span_is_named
    found = order.key_write_difference([[:psg, 0, 0x9F, 150_000]])

    assert_match(/voice of the PSG .* at clock 150000 \(value \$9F\)/, found)
  end

  def test_key_writes_inside_a_wake_or_blank_work_are_allowed
    writes = [[:fm, 0x28, 0xF0, 106_000], [:psg, 0, 0x9F, 250_500], [:fm, 0x30, 1, 150_000], [:psg, 0, 0x0F, 150_000]]

    assert_nil order.key_write_difference(writes)
  end

  def test_writes_before_the_first_wake_clock_are_not_the_programs
    assert_nil order.key_write_difference([[:fm, 0x28, 0x00, 10]], starts: 100)
  end

  # The core sometimes makes one period a sample short where a frame ends. Each wake is held to its
  # own logged overflow, so a period of one sample less than its neighbours is allowed.
  def test_a_period_a_sample_short_is_allowed
    sample = Genesis::TimerBSchedule::TICK_CYCLES / 16
    moments = [100_000, 100_000 + (2 * TICK) - 500, 100_000 + (4 * TICK) - 1100]
    overflows = [100_000 + 10, 100_000 + (2 * TICK) + 10, 100_000 + (4 * TICK) - sample + 10]
    arrivals = overflows.flat_map { |at| wake(at + 300) }

    assert_nil order(arrivals: arrivals, overflows: overflows, moments: moments, blanks: []).difference
  end

  def test_a_blank_with_no_blank_work_is_named
    found = order(arrivals: [*wake(105_300), *wake(205_300), *wake(305_300)]).difference

    assert_match(/blank 1 \(due at clock 250000\) had no blank work after its arrival \(clock 250100\)/, found)
  end

  # Blank work belongs to the blank whose arrival it follows, not to the blank in the same place
  # in the list: here only the second blank has work.
  def test_blank_work_is_paired_with_its_blank_by_clock
    blanks = [Blank.new(150_000, 150_100), Blank.new(250_000, 250_100)]
    found = order(blanks: blanks).difference

    assert_match(/blank 1 \(due at clock 150000\) had no blank work after its arrival \(clock 150100\)/, found)
  end

  def test_a_wake_due_after_the_blank_entered_by_its_blank_work_is_named
    found = order(arrivals: [*wake(105_300), *wake(205_300), *blank_work(305_100, 5000)] +
                            [Arrival.new(:wake, 305_300), Arrival.new(:wake_returns, 305_900)]).difference

    assert_match(/wake 3 .*was entered by the work for blank 1 \(due at clock 250000\), though the wake is due at or after that blank/, found)
  end

  # A wake with no entry that the run was long enough to owe, though no later overflow came.
  def test_a_wake_never_entered_before_the_run_ended_is_named
    blanks = [BLANK, Blank.new(300_500, 300_600)]
    found = order(arrivals: [*wake(105_300), *wake(205_300), *blank_work(250_300), *blank_work(310_000)],
                  blanks: blanks).difference

    assert_match(/wake 3 \(due at clock 300000\) was never entered, though the run went on to clock 311000/, found)
  end

  def test_records_the_emulator_dropped_make_the_order_unreadable
    assert_match(/dropped 3 records/, order(records_missed: 3).difference)
  end
end
