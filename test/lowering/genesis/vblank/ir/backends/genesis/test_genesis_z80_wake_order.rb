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

  # Three wakes six and a half ticks apart, and one blank between the second and the third.
  MOMENTS = [100_000, 204_832, 309_664].freeze
  BLANK = Blank.new(260_000, 260_100)

  # The timer runs out a little after the first moment and then as the plan's rate counts from it
  # (seven ticks on, then thirteen from the first), and the program enters each wake soon after,
  # working for 2000 cycles.
  OVERFLOWS = [105_000, 217_896, 314_664].freeze

  private def wake(entered, length = 2000)
    [Arrival.new(:wake, entered), Arrival.new(:wake_returns, entered + length)]
  end

  private def blank_work(begins, length = 1000)
    [Arrival.new(:blank_work, begins), Arrival.new(:blank_work_returns, begins + length)]
  end

  private def order(arrivals: nil, overflows: OVERFLOWS, moments: MOMENTS, blanks: [BLANK], **settings)
    arrivals ||= [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964)]
    Order.new(moments: moments, overflows: overflows, arrivals: arrivals.sort_by(&:cycle), blanks: blanks, **settings)
  end

  def test_a_schedule_that_follows_every_rule_has_no_difference
    assert_nil order.difference
  end

  def test_a_wake_entered_before_its_overflow_is_named
    found = order(arrivals: [*wake(104_000), *wake(218_196), *blank_work(260_300), *wake(314_964)]).difference

    assert_match(/wake 1 .*entered at clock 104000, 1000 before the timer ran out for it \(clock 105000\)/, found)
  end

  def test_a_wake_entered_a_little_before_its_overflow_is_allowed_where_the_chip_runs_in_samples
    arrivals = [*wake(104_000), *wake(218_196), *blank_work(260_300), *wake(314_964)]

    assert_nil order(arrivals: arrivals, entered_early_by: 1008).difference
    assert_match(/wake 1 /, order(arrivals: arrivals, entered_early_by: 999).difference)
  end

  def test_a_wake_entered_after_the_next_overflow_is_named
    moments = [100_000, 204_832, 204_832 + TICK, 309_664]
    overflows = [105_000, 217_896, 217_896 + TICK, 314_664]
    entered = ->(second) { [*wake(105_300), *wake(second), *wake(overflows[2] + 5000), *wake(314_964)] }
    found = order(arrivals: entered.(overflows[2] + 300), overflows: overflows, moments: moments, blanks: []).difference

    assert_match(/wake 2 .*entered at clock #{overflows[2] + 300}, 300 after the timer ran out again for wake 3 \(clock #{overflows[2]}\)/o, found)
    assert_nil order(arrivals: entered.(218_196), overflows: overflows, moments: moments, blanks: []).difference
  end

  def test_an_overflow_before_its_moment_is_named
    found = order(overflows: [99_000, 217_896, 314_664]).difference

    assert_match(/timer ran out for wake 1 .*at clock 99000, 1000 before its moment/, found)
  end

  # Every overflow is held to its own wake's moment: not before it, even by a cycle, and less than
  # a tick and +late_by+ after it, the first as much as any other.
  def test_every_overflow_is_held_to_its_moment_and_a_tick_and_the_late_allowance_after_it
    first_arrivals = ->(overflows) { [*wake(overflows[0] + 300), *wake(overflows[1] + 300), *blank_work(260_300), *wake(overflows[2] + 300)] }
    check = lambda do |at, to, **settings|
      overflows = [105_000, 105_000 + (7 * TICK), 105_000 + (13 * TICK)]
      overflows[at] = to
      order(overflows: overflows, arrivals: first_arrivals.(overflows), **settings).difference
    end
    late = { late_by: 500, first_remainder: nil }

    assert_nil check.(0, 100_000, **late)
    assert_match(/wake 1 .*at clock 99999, 1 before its moment/, check.(0, 99_999, **late))
    assert_nil check.(0, 100_000 + TICK + 499, **late)
    assert_match(/wake 1 .*#{TICK + 500} after its moment, which is a whole tick \(#{TICK}\) and 500 or more/o, check.(0, 100_000 + TICK + 500, **late))
    assert_match(/wake 2 .*at clock 204831, 1 before its moment/, check.(1, 204_831, **late))
    assert_match(/wake 3 .*#{TICK + 500} after its moment/o, check.(2, 309_664 + TICK + 500, **late))
  end

  private def first_arrivals(first, second: 7, third: 14)
    [*wake(first + 300), *wake(first + (second * TICK) + 300), *blank_work(260_300), *wake(first + (third * TICK) + 300)]
  end

  # Every overflow after the first is exactly the plan's rate counted from it, taking the first to
  # have fallen +first_remainder+ past its moment: a sample off either way, and a count a tick too
  # long or too short, are each named, wherever the wake falls in its tick.
  def test_a_later_overflow_off_the_plans_rate_is_named
    rate = ->(seconds, thirds) { [105_000, 105_000 + seconds * TICK, 105_000 + thirds * TICK] }
    check = lambda do |overflows|
      order(overflows: overflows, arrivals: first_arrivals(105_000, third: 13), first_remainder: 5000, late_by: TICK).difference
    end

    assert_nil check.(rate.(7, 13))
    # A tick short is before the wake's moment, which is named first.
    assert_match(/wake 2 .*before its moment/, check.([105_000, 105_000 + (6 * TICK), 105_000 + (13 * TICK)]))
    [-1008, 1008, TICK].each do |off|
      assert_match(/wake 2 .*puts it at clock #{105_000 + (7 * TICK)} \(#{off} off\)/, check.([105_000, 105_000 + (7 * TICK) + off, 105_000 + (13 * TICK)]), "wake 2 #{off} off")
      assert_match(/wake 3 .*\(#{off} off\)/, check.([105_000, 105_000 + (7 * TICK), 105_000 + (13 * TICK) + off]), "wake 3 #{off} off")
    end
  end

  # The remainder says which tick the second wake is counted into: with the first overflow 6000
  # past its moment, the second wake (104832 after the first) falls in the sixth tick; with 1000
  # past, in the seventh.
  def test_the_first_remainder_decides_the_tick_a_later_wake_is_counted_into
    moments = [100_000, 100_000 + (6 * TICK) + 2000]
    check = lambda do |remainder, ticks|
      order(moments: moments, overflows: [100_000 + remainder, 100_000 + remainder + (ticks * TICK)],
            arrivals: [*wake(100_000 + remainder + 300), *wake(100_000 + remainder + (ticks * TICK) + 300)], blanks: [],
            first_remainder: remainder, late_by: TICK).difference
    end

    assert_nil check.(6000, 6)
    assert_nil check.(1000, 7)
    assert_match(/wake 2 .*\(#{TICK} off\)/o, check.(6000, 7))
    assert_match(/wake 2 .*before its moment/, check.(1000, 6))
  end

  # What the clock driver holds every overflow to (Runtime::ClockDriver): a tick and its start's
  # lateness after the moment and not a cycle before it, and a later wake a chip sample off the rate
  # from the first is named however early in its tick the wake falls.
  def test_the_clock_drivers_bounds_name_an_early_overflow_a_late_one_and_a_later_wake_a_sample_off
    driver = Genesis::Runtime::ClockDriver
    sample = driver::CHIP_SAMPLE_CYCLES
    settings = { late_by: driver::START_LATE_CYCLES, first_remainder: 5000 }
    overflows = ->(first) { [first, first + (7 * TICK), first + (13 * TICK)] }
    check = ->(first, arrivals_first = first) { order(overflows: overflows.(first), arrivals: first_arrivals(arrivals_first, second: 7, third: 13), **settings).difference }

    assert_nil check.(100_000)
    assert_match(/wake 1 .*before its moment/, check.(99_999))
    alone = ->(first) { order(moments: [100_000], overflows: [first], arrivals: wake(first + 300), blanks: [], **settings).difference }
    assert_nil alone.(100_000 + TICK + driver::START_LATE_CYCLES - 1)
    assert_match(/wake 1 .*after its moment/, alone.(100_000 + TICK + driver::START_LATE_CYCLES))
    off = overflows.(100_000)
    off[1] += sample
    assert_match(/wake 2 .*#{sample} off/, order(overflows: off, arrivals: first_arrivals(100_000, second: 7, third: 13), **settings).difference)
  end

  # A batch of requests the 68000 put in the ring at clock 150_000 is taken in the first wake the
  # Z80
  # enters after it: here the second wake (218_196 to 220_196).
  def test_a_batch_is_taken_in_the_first_wake_entered_after_it_was_put_in
    taken = ->(at) { Arrival.new(:batch_taken, at) }
    arrivals = ->(*takes) { [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964), *takes.map(&taken)] }
    check = ->(*takes) { order(arrivals: arrivals.(*takes), batches: [150_000]).difference }

    assert_nil check.(219_000)
    assert_match(/batch 1 \(put in the ring at clock 150000\) was taken at clock 315500, outside the first wake .*218196 to 220196/, check.(315_500))
    assert_match(/batch 1 .*taken at clock 105500, outside/, check.(105_500))
    assert_match(/batch 1 .*was not taken by the wake entered at clock 218196/, check.call)
    assert_nil order(arrivals: arrivals.(219_000), batches: [400_000]).difference, "put in after the last wake: nothing to hold it to"
  end

  def test_blank_work_before_an_earlier_wake_returned_is_named
    found = order(arrivals: [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964)]
                              .reject { |a| a.kind == :wake_returns && a.cycle == 220_196 } +
                            [Arrival.new(:wake_returns, 260_600)]).difference

    assert_match(/blank work for blank 1 .*began at clock 260300, before wake 2 \(due at clock 204832\) had returned \(clock 260600\)/, found)
  end

  def test_blank_work_before_the_blanks_arrival_is_named
    found = order(arrivals: [*wake(105_300), *wake(218_196), *blank_work(260_000), *wake(314_964)]).difference

    assert_match(/blank work for blank 1 .*began at clock 260000, 100 before the blank's arrival \(clock 260100\)/, found)
  end

  def test_a_later_wake_entered_before_blank_work_is_named
    found = order(moments: [100_000, 204_832, 260_000], overflows: [105_000, 217_896, 266_280],
                  arrivals: [*wake(105_300), *wake(218_196), *wake(266_330), *blank_work(266_600)]).difference

    assert_match(/wake 3 .*entered at clock 266330, 270 before the blank work for blank 1 .*began/, found)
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
    writes = [[:fm, 0x28, 0xF0, 106_000], [:psg, 0, 0x9F, 260_500], [:fm, 0x30, 1, 150_000], [:psg, 0, 0x0F, 150_000]]

    assert_nil order.key_write_difference(writes)
  end

  def test_writes_before_the_first_wake_clock_are_not_the_programs
    assert_nil order.key_write_difference([[:fm, 0x28, 0x00, 10]], starts: 100)
  end

  def test_a_blank_with_no_blank_work_is_named
    found = order(arrivals: [*wake(105_300), *wake(218_196), *wake(314_964)]).difference

    assert_match(/blank 1 \(due at clock 260000\) had no blank work after its arrival \(clock 260100\)/, found)
  end

  # Blank work belongs to the blank whose arrival it follows, not to the blank in the same place
  # in the list: here only the second blank has work.
  def test_blank_work_is_paired_with_its_blank_by_clock
    blanks = [Blank.new(150_000, 150_100), Blank.new(260_000, 260_100)]
    found = order(blanks: blanks).difference

    assert_match(/blank 1 \(due at clock 150000\) had no blank work after its arrival \(clock 150100\)/, found)
  end

  def test_a_wake_due_after_the_blank_entered_by_its_blank_work_is_named
    found = order(arrivals: [*wake(105_300), *wake(218_196), *blank_work(314_864, 5000)] +
                            [Arrival.new(:wake, 314_964), Arrival.new(:wake_returns, 305_900)]).difference

    assert_match(/wake 3 .*was entered by the work for blank 1 \(due at clock 260000\), though the wake is due at or after that blank/, found)
  end

  # A wake with no entry that the run was long enough to owe, though no later overflow came.
  def test_a_wake_never_entered_before_the_run_ended_is_named
    blanks = [BLANK, Blank.new(300_500, 300_600)]
    found = order(arrivals: [*wake(105_300), *wake(218_196), *blank_work(260_300), *blank_work(310_000)],
                  blanks: blanks).difference

    assert_match(/wake 3 \(due at clock 309664\) was never entered, though the run went on to clock 314664/, found)
  end

  def test_records_the_emulator_dropped_make_the_order_unreadable
    assert_match(/dropped 3 records/, order(records_missed: 3).difference)
  end
end
