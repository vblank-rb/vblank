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

  # A batch of requests is taken inside the first wake due at or after the blank that ends its
  # pass, as the interpreter picks them up: a blank at 150_000 is before the second wake (due at
  # 204_832, entered 218_196 to 220_196), which is the first at or after it.
  def test_a_batch_is_taken_in_the_first_wake_due_at_or_after_its_blank
    taken = ->(at) { Arrival.new(:batch_taken, at) }
    arrivals = ->(*takes) { [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964), *takes.map(&taken)] }
    batch = ->(moment, put_in: 140_000, tag: 2) { Order::Batch.new(tag: tag, moment: moment, put_in: put_in) }
    check = ->(*takes, of: batch.(150_000)) { order(arrivals: arrivals.(*takes), batches: [of]).difference }

    assert_nil check.(219_000)
    assert_match(/batch 1 \(blank 2, put in the ring at clock 140000\) was taken at clock 315500, outside wake 2 \(clocks 218196 to 220196\)/, check.(315_500))
    assert_match(/batch 1 .*taken at clock 105500, outside wake 2/, check.(105_500))
    assert_match(/batch 1 .*was not taken by wake 2/, check.call)
    assert_nil order(arrivals: arrivals.(219_000), batches: [batch.(400_000)]).difference, "its blank is after the last wake: nothing to hold it to"
    # A blank exactly at a wake's moment is one the wake is at, and one a cycle after it is not.
    assert_nil check.(219_000, of: batch.(204_832))
    assert_match(/batch 1 .*was taken at clock 219000, outside wake 3/, check.(219_000, of: batch.(204_833)))
    assert_nil check.(315_000, of: batch.(204_833))
  end

  # A wake due before the blank that is entered after the batch was put in does not take it: it is
  # not at the blank yet. The wake due after is the one, so it is named when the earlier one takes
  # it.
  def test_a_wake_entered_after_the_batch_but_due_before_its_blank_does_not_take_it
    arrivals = [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964), Arrival.new(:batch_taken, 106_000)]
    found = order(arrivals: arrivals, batches: [Order::Batch.new(tag: 2, moment: 150_000, put_in: 100_000)]).difference

    assert_match(/batch 1 .*taken at clock 106000, outside wake 2/, found)
  end

  # A batch put in after the wake that was due at or after its blank was entered could not have been
  # taken by it: the 68000 put it in too late.
  def test_a_batch_put_in_after_its_wake_was_entered_is_named
    arrivals = [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964), Arrival.new(:batch_taken, 315_500)]
    found = order(arrivals: arrivals, batches: [Order::Batch.new(tag: 2, moment: 150_000, put_in: 218_500)]).difference

    assert_match(/batch 1 \(blank 2, put in the ring at clock 218500\) was put in the ring after wake 2 .*was entered/, found)
  end

  # Each batch is held to its own blank, by the tag it carries, so the second batch of two is held
  # to the wake its blank names and not to the next wake after the first.
  def test_each_batch_is_held_to_the_wake_its_own_blank_names
    batches = [Order::Batch.new(tag: 2, moment: 150_000, put_in: 140_000), Order::Batch.new(tag: 3, moment: 250_000, put_in: 240_000)]
    arrivals = ->(*takes) { [*wake(105_300), *wake(218_196), *blank_work(260_300), *wake(314_964), *takes.map { |at| Arrival.new(:batch_taken, at) }] }

    assert_nil order(arrivals: arrivals.(219_000, 315_500), batches: batches).difference
    assert_match(/batch 2 \(blank 3, .*taken at clock 219500, outside wake 3/, order(arrivals: arrivals.(219_000, 219_500), batches: batches).difference)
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

  # The run can end while the Z80 is in a wake, so the record has the wake's entry and no return.
  # What it writes after its last record is still inside that wake; a write between two finished
  # wakes is still outside every wake.
  def test_a_key_write_after_the_last_record_of_a_wake_the_run_ended_in_is_inside_it
    order = order(arrivals: [*wake(105_300), Arrival.new(:wake, 218_196)])

    assert_nil order.key_write_difference([[:psg, 0, 0x9F, 230_000]])
    assert_match(/outside every wake/, order.key_write_difference([[:psg, 0, 0x9F, 150_000]]))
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
  # --- How late after its overflow a key write may be ---

  # Overflows a wake's period apart, far more than the retail driver's lateness.
  PERIOD = 1_000_000
  SPACED = [105_000, 105_000 + PERIOD, 105_000 + (2 * PERIOD)].freeze

  private def late_by(writes) = order(overflows: SPACED).key_write_lateness_difference(writes)

  # A write at the retail driver's 95th percentile after the overflow is allowed, one cycle past it
  # is named, and so is one a whole wake late (made in the wake after its own).
  def test_a_psg_volume_write_past_what_the_retail_driver_takes_is_named
    most = Order::PSG_VOLUME_LATE_BY_MOST

    assert_nil late_by([[:psg, 0, 0x9F, SPACED.first + most]])
    assert_match(/voice of the PSG .*at clock #{SPACED.first + most + 1}, #{most + 1} cycles after its wake's overflow/,
                 late_by([[:psg, 0, 0x9F, SPACED.first + most + 1]]))
    assert_match(/voice of the PSG/, late_by([[:psg, 0, 0x9F, SPACED.first + PERIOD - 1]]))
  end

  def test_an_fm_key_on_past_what_the_retail_driver_takes_is_named
    most = Order::FM_KEY_ON_LATE_BY_MOST

    assert_nil late_by([[:fm, 0x28, 0xF0, SPACED.first + most]])
    assert_match(/note of the FM chip was started .*#{most + 1} cycles after/, late_by([[:fm, 0x28, 0xF0, SPACED.first + most + 1]]))
  end

  # A wake that loads an instrument (eight or more of the operator registers) is held to what the
  # retail driver takes in such a tick, which is later.
  def test_a_write_after_an_instrument_load_has_the_later_limit
    loading = Array.new(Order::INSTRUMENT_LOAD_WRITES) { |at| [:fm, 0x30 + at, 1, SPACED.first + 1_000 + at] }
    key_on = ->(late) { [:fm, 0x28, 0xF0, SPACED.first + late] }
    most = Order::FM_KEY_ON_AFTER_LOAD_LATE_BY_MOST

    assert_nil late_by([*loading, key_on.(most)])
    assert_match(/#{most + 1} cycles after its wake's overflow, over the #{most} the retail sound driver takes in a tick that loads an instrument/,
                 late_by([*loading, key_on.(most + 1)]))
    assert_nil late_by([*loading.first(Order::INSTRUMENT_LOAD_WRITES - 1), key_on.(Order::FM_KEY_ON_LATE_BY_MOST)])
    refute_nil late_by([*loading.first(Order::INSTRUMENT_LOAD_WRITES - 1), key_on.(Order::FM_KEY_ON_LATE_BY_MOST + 1)])
  end

  def test_an_fm_key_off_is_not_held_and_a_write_is_late_from_the_overflow_before_it
    second = SPACED[1]

    assert_nil late_by([[:fm, 0x28, 0x01, SPACED.first + PERIOD - 1], [:psg, 0, 0x9F, second + 1_000], [:fm, 0x30, 1, second + 900_000],
                        [:psg, 0, 0x0F, second + 900_000]])
  end
end
