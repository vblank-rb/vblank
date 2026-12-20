# frozen_string_literal: true

# Which overflow of the FM chip's Timer B woke a wake of the Z80, for the tests that hold a
# recording's reader to the chip's clock (test_genesis_z80_recordings_skeleton.rb and
# test_genesis_z80_recorded_parts.rb). Included by a test class whose +played+ has +wakes+,
# +wake_returns+ and +ticks_b+, each a clock of the console.
module WokenByOverflow
  # The core logs an overflow as the chip sample it ran out in ends, so a wake that sees the flag
  # enters up to this many cycles before its overflow is logged.
  OVERFLOW_LOG_LAG_CYCLES = VBlank::IR::Backends::Genesis::Runtime::ClockDriver::CHIP_SAMPLE_CYCLES

  # The overflow nearest the entry of wake +wake_index+ (from 0). Fails if the nearest is not one
  # the wake can have been woken by: logged up to a chip sample after the entry, or, for a wake
  # that came late (blank work, a wake before it that ran on), one after the entry of the wake
  # before, since that wake took the ones up to there.
  private def woken_by_overflow(played, wake_index)
    entered = played.wakes.fetch(wake_index)
    overflow = played.ticks_b.min_by { |clock| (clock - entered).abs }
    if overflow >= entered
      assert_operator overflow - entered, :<=, OVERFLOW_LOG_LAG_CYCLES,
                      "wake #{wake_index + 1} enters before its overflow by more than the log's lag"
    elsif wake_index.positive?
      assert_operator overflow, :>, played.wakes.fetch(wake_index - 1) - OVERFLOW_LOG_LAG_CYCLES,
                      "wake #{wake_index + 1} and the wake before it have the same overflow"
    end
    overflow
  end
end
