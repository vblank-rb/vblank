# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The Z80 of a Genesis game built with the Z80 clock driver and its sound log (test build only)
# makes the sound log's entries for the requests it takes (the one that logs a sound), in a ring of
# its own in its memory. The checked run reads that ring as the interpreter's entries, with the
# clock each was made at, and holds each to the 68000's log and to the wake it was made in
# (Genesis::Z80WakeOrder).
class TestGenesisZ80Log < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Arrival = Genesis::Z80WakeOrder::Arrival

  FRAMES = 60

  private def program
    SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })
  end

  private def played
    Runtime::ClockDriver.with_clock_driver_built(z80_log: true) { Genesis::CheckedRun.new.run(program, frames: FRAMES) }
  end

  private def run_with_log_changed(&change)
    run = Class.new(Genesis::CheckedRun) { define_method(:z80_log) { super()&.then(&change) } }
    Runtime::ClockDriver.with_clock_driver_built(z80_log: true) { run.new.run(program, frames: FRAMES) }
  end

  def test_the_z80_logs_the_entries_it_is_asked_for_and_the_checked_run_holds_them_to_the_68000s
    log = played.z80_log

    assert_operator log.entries.size, :>=, 1, "the Z80 made an entry"
    assert_equal log.entries.size, log.arrivals.count { |arrival| arrival.kind == :log_entry }, "an arrival for each entry"
  end

  def test_a_game_built_without_the_log_has_none
    log = Runtime::ClockDriver.with_clock_driver_built { Genesis::CheckedRun.new.run(program, frames: FRAMES) }.z80_log

    assert_empty log.entries
    assert_equal 0, log.arrivals.count { |arrival| arrival.kind == :log_entry }
  end

  # An entry the 68000 never logged: the Z80 made a sound the game did not ask for.
  def test_an_entry_the_68000_did_not_log_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(entries: [[:no_such_entry]] + log.entries.drop(1)) }
    end

    assert_match(/entry 1 of the Z80's sound log .* is not in the 68000's log/, failure.message)
  end

  # An entry made outside every wake: the clock of the Z80's first entry moved to before the first
  # wake.
  def test_an_entry_made_outside_every_wake_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed do |log|
        moved = log.arrivals.map { |arrival| arrival.kind == :log_entry ? arrival.with(cycle: 1) : arrival }
        log.with(arrivals: moved.sort_by(&:cycle))
      end
    end

    assert_match(/entry 1 of the Z80's sound log was made at clock \d+, outside every wake/, failure.message)
  end

  # The rule's edge: an entry at the clock a wake returns is inside it, and one a cycle later is
  # not.
  def test_an_entry_a_cycle_after_the_wake_returns_is_outside_it
    order = lambda do |entry_at|
      arrivals = [Arrival.new(:wake, 100), Arrival.new(:log_entry, entry_at), Arrival.new(:wake_returns, 200)].sort_by(&:cycle)
      Genesis::Z80WakeOrder.new(moments: [100], overflows: [100], arrivals: arrivals, blanks: []).difference
    end

    assert_nil order.call(200)
    assert_nil order.call(100)
    assert_match(/entry 1 of the Z80's sound log was made at clock 201, outside every wake/, order.call(201))
    assert_match(/entry 1 of the Z80's sound log was made at clock 99, outside every wake/, order.call(99))
  end
end
