# frozen_string_literal: true

require "test_helper"

# Genesis::Z80Start holds the write that loads the timer for the first wake to the counted
# instruction lengths after the 68000's go-ahead, and the count it loaded to the one the Z80's own
# count of the time since the blank gives. The facts are made by hand, so each failure is the one
# named; test_genesis_z80_checked_run.rb changes a real run's.
class TestGenesisZ80Start < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  TICK = Genesis::TimerBSchedule::TICK_CYCLES

  COUNTER_BYTE = 0xEB # the counter's first value past its jump: 17 lines into the blank
  LOOP_TICKS = 5
  BLANK_ARRIVAL = 1_000_000
  LINE_SEEN = 2_000_000
  WAITED = 7 * Driver::POLL_TURN_CYCLES # seven turns of the Z80's look at the flag

  # The earliest the write can end after the go-ahead, and the first wake three ticks and a bit
  # after the time the Z80 counts.
  private def least
    lines = Driver.lines_since_blank(COUNTER_BYTE)
    LINE_SEEN + (Driver::M68K_STORE_CYCLES * 7) +
      ((Driver::START_TSTATES + (lines * Driver::LOOP_TSTATES) + (LOOP_TICKS * Driver::TICK_TURN_EXTRA_TSTATES)) * Driver::CYCLES_A_TSTATE)
  end

  # The first wake is three ticks and a bit after the time the Z80 counts the throw-away tick to
  # have run out, so it loads four, and the first overflow falls a tick less that bit past it.
  private def facts(write_end: least + 100, first_ticks: 4, first_remainder: TICK - 1234, **changes)
    counted = Driver.counted_timer_clock(BLANK_ARRIVAL, COUNTER_BYTE, LOOP_TICKS, WAITED)
    Genesis::Z80Start::Facts.new(line_seen: LINE_SEEN, write_end: write_end, blank_arrival: BLANK_ARRIVAL,
                                 first_moment: counted + (3 * TICK) + 1234, counter_byte: COUNTER_BYTE,
                                 loop_ticks: LOOP_TICKS, first_ticks: first_ticks, waited: WAITED,
                                 first_remainder: first_remainder, **changes)
  end

  private def difference(**changes) = Genesis::Z80Start.new(facts(**changes)).difference

  def test_a_start_inside_the_window_with_the_counted_ticks_has_no_difference
    assert_nil difference
  end

  def test_the_counter_byte_is_read_as_the_hardware_runs_it
    assert_equal [0, 10, 17, 255 - 0xE0 + 6, 38, 38 + 0xDF], [0xE0, 0xEA, 0xEB, 0xFF, 0x00, 0xDF].map { |byte| Driver.lines_since_blank(byte) }
  end

  def test_a_write_a_tick_late_is_named
    assert_match(/loaded the timer at clock \d+, which is #{TICK + 100} from the earliest/o, difference(write_end: least + 100 + TICK))
  end

  def test_the_window_is_held_at_both_ends
    assert_nil difference(write_end: least)
    assert_nil difference(write_end: least + Driver::START_WINDOW_CYCLES - 1)
    assert_match(/loaded the timer at clock/, difference(write_end: least - 1))
    assert_match(/loaded the timer at clock/, difference(write_end: least + Driver::START_WINDOW_CYCLES))
  end

  def test_a_count_a_tick_higher_or_lower_is_named
    assert_match(/loaded the timer for 5 ticks, where the time it counted .* give 4/, difference(first_ticks: 5))
    assert_match(/loaded the timer for 3 ticks, where .* give 4/, difference(first_ticks: 3))
  end

  # The cycles the first overflow falls past the wake are the ones the time the Z80 counted gives,
  # to within a cycle: its moments are whole cycles and the interpreter's can have a part of one.
  def test_a_remainder_more_than_a_cycle_off_is_named
    assert_nil difference(first_remainder: TICK - 1234 + 1)
    assert_nil difference(first_remainder: TICK - 1234 - 1)
    assert_match(/kept #{TICK - 1232} cycles .* gives #{TICK - 1234}/o, difference(first_remainder: TICK - 1232))
    assert_match(/kept #{TICK - 1236} cycles/o, difference(first_remainder: TICK - 1236))
  end

  # The looks at the flag add to the time the first count is taken from, so a Z80 that waited
  # longer for the throw-away tick counts a later first wake.
  def test_the_time_waited_for_the_throw_away_tick_moves_the_counted_clock
    base = Driver.counted_timer_clock(BLANK_ARRIVAL, COUNTER_BYTE, LOOP_TICKS, 0)

    assert_equal base + 5000, Driver.counted_timer_clock(BLANK_ARRIVAL, COUNTER_BYTE, LOOP_TICKS, 5000)
  end
end
