# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# What one tick of the Z80's sound program costs the Z80, from its entry (wake_entry) to its return
# (wake_return) on the emulator's clock, held to the cost of the tick of the sound driver Compile
# wrote for a game on this console (Runtime::ClockDriver::COMPILE_TICK_P95_TSTATES, whose comment
# says where that figure was measured). Test build of the Z80 clock driver only.
class TestGenesisZ80TickCost < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver

  FRAMES = 60

  private def program
    SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })
  end

  # The T-states of each tick the run made: the clock from each wake's entry to its return, over the
  # Z80's 15 cycles of the console's count to a T-state.
  private def tick_tstates
    log = Driver.with_clock_driver_built(z80_log: true) { Genesis::CheckedRun.new.run(program, frames: FRAMES) }.z80_log
    spans = log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end
    assert_operator spans.size, :>=, 40, "a tick for each wake"
    spans
  end

  private def within?(ticks, budget) = ticks.max <= budget

  def test_every_tick_costs_no_more_than_compiles_95th_percentile_tick
    ticks = tick_tstates

    assert within?(ticks, Driver::COMPILE_TICK_P95_TSTATES),
           "the heaviest tick took #{ticks.max} T-states, over the #{Driver::COMPILE_TICK_P95_TSTATES} of Compile's driver"
  end

  # The check can fail: the budget one T-state under the heaviest tick refuses it, and the figure it
  # is held to is the measured one.
  def test_the_budget_check_refuses_a_tick_over_it
    ticks = tick_tstates

    refute within?(ticks, ticks.max - 1)
    assert_equal [10_728, 15_640], [Driver::COMPILE_TICK_MEDIAN_TSTATES, Driver::COMPILE_TICK_P95_TSTATES]
  end
end
