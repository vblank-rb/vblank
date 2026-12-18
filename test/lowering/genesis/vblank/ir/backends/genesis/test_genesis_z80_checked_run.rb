# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The Genesis's checked run reads the sound processor's own log (where the Z80 entered each wake,
# and each overflow of the chip's second timer) and holds it to the interpreter's wake moments
# (Genesis::Z80WakeOrder), beside the 68000's routines. (Test build of the Z80 clock driver only.)
class TestGenesisZ80CheckedRun < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime

  FRAMES = 60

  private def program
    SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })
  end

  private def played
    Runtime::ClockDriver.with_clock_driver_built { Genesis::CheckedRun.new.run(program, frames: FRAMES) }
  end

  def test_the_checked_run_reads_the_z80s_wakes_and_overflows_and_holds_them_to_the_interpreter
    log = played.z80_log

    assert_operator log.wakes, :>=, 40, "the Z80 entered a wake for each overflow"
    assert_equal log.wakes, log.overflows.size, "an overflow for each wake entered"
    assert_equal 0, log.records_missed
  end

  # A checked run whose Z80 log is changed on the way to the check, to show the check reads it:
  # every overflow a tick late (the wakes entered before it) and the last wakes' entries gone (a run
  # cut short).
  private def run_with_log_changed(&change)
    run = Class.new(Genesis::CheckedRun) { define_method(:z80_log) { super()&.then(&change) } }
    Runtime::ClockDriver.with_clock_driver_built { run.new.run(program, frames: FRAMES) }
  end

  def test_overflows_a_tick_late_are_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(overflows: log.overflows.map { |clock| clock + Genesis::TimerBSchedule::TICK_CYCLES }) }
    end

    assert_match(/the timer ran out for wake 1 .*after its moment/, failure.message)
  end

  # The write that starts the timer logged a tick after the go-ahead's instruction lengths say:
  # only the write against the 68000's go-ahead shows it.
  def test_a_start_a_tick_late_is_named_by_the_checked_run
    tick = Genesis::TimerBSchedule::TICK_CYCLES
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed do |log|
        log.with(arrivals: log.arrivals.map { |arrival| arrival.kind == :timer_loaded ? arrival.with(cycle: arrival.cycle + tick) : arrival })
      end
    end

    assert_match(/loaded the timer at clock \d+, which is \d+ from the earliest/, failure.message)
  end

  # A first load one count higher than the Z80's own time gives.
  def test_a_first_count_one_higher_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(start: log.start.with(first_ticks: log.start.first_ticks + 1)) }
    end

    assert_match(/loaded the timer for \d+ ticks, where the time it counted/, failure.message)
  end

  # The remainder the Z80 kept for the first overflow, two cycles off what its count gives (the
  # check allows one, for the moments the Z80 counts in whole cycles).
  def test_a_first_remainder_two_cycles_off_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(start: log.start.with(first_remainder: log.start.first_remainder + 2)) }
    end

    assert_match(/the Z80 kept \d+ cycles as the first overflow's fall past the first wake's moment/, failure.message)
  end

  def test_a_later_overflow_a_chip_sample_off_the_plans_rate_is_named_by_the_checked_run
    sample = Runtime::ClockDriver::CHIP_SAMPLE_CYCLES
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(overflows: log.overflows.each_with_index.map { |clock, at| at == 4 ? clock - sample : clock }) }
    end

    assert_match(/wake 5 .*plan's rate counted from the first overflow puts it at clock/, failure.message)
  end

  # The batches of a game that asks for sound are held to the interpreter's pickup: a batch is taken
  # inside the first wake due at or after the blank that ends its pass. Here the first batch taken
  # is moved into the wake after the one that took it, as a Z80 a wake late would take it.
  def test_a_batch_taken_a_wake_late_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed do |log|
        taken = log.arrivals.index { |arrival| arrival.kind == :batch_taken }
        wakes = log.arrivals.select { |arrival| arrival.kind == :wake }
        wake_after = wakes.find { |arrival| arrival.cycle > log.arrivals.fetch(taken).cycle }
        log.with(arrivals: log.arrivals.each_with_index.map { |arrival, at| at == taken ? arrival.with(cycle: wake_after.cycle + 100) : arrival }
                                      .sort_by(&:cycle))
      end
    end

    assert_match(/batch \d+ \(blank \d+, put in the ring at clock \d+\) was taken at clock \d+, outside wake \d+/, failure.message)
  end

  # A game whose batches are all taken where the interpreter picks them up passes, and the run does
  # hold batches: the checker reads the ring's tags and the 68000's publishes (not nothing).
  def test_the_checked_run_holds_the_batches_the_game_published
    log = played.z80_log

    assert_operator log.batches.size, :>=, 2
    assert_equal log.batches.size, log.arrivals.count { |arrival| arrival.kind == :batch_taken }
  end

  def test_a_run_cut_short_of_its_last_wakes_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_log_changed { |log| log.with(arrivals: log.arrivals.first(log.arrivals.size - 8)) }
    end

    assert_match(/was never entered/, failure.message)
  end

  def test_a_game_built_without_the_clock_driver_has_no_z80_log
    assert_nil Genesis::CheckedRun.new.run(program, frames: 10).z80_log
  end
end
