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

  # The earliest the write can end after the go-ahead, and the first wake three ticks and a bit
  # after the time the Z80 counts.
  private def least
    lines = Driver.lines_since_blank(COUNTER_BYTE)
    LINE_SEEN + (Driver::M68K_STORE_CYCLES * 7) +
      ((Driver::START_TSTATES + (lines * Driver::LOOP_TSTATES) + (LOOP_TICKS * Driver::TICK_TURN_EXTRA_TSTATES)) * Driver::CYCLES_A_TSTATE)
  end

  private def facts(write_end: least + 100, first_ticks: 4, **changes)
    counted = Driver.counted_write_clock(BLANK_ARRIVAL, COUNTER_BYTE, LOOP_TICKS)
    Genesis::Z80Start::Facts.new(line_seen: LINE_SEEN, write_end: write_end, blank_arrival: BLANK_ARRIVAL,
                                 first_moment: counted + (3 * TICK) + 1234, counter_byte: COUNTER_BYTE,
                                 loop_ticks: LOOP_TICKS, first_ticks: first_ticks, **changes)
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
end
