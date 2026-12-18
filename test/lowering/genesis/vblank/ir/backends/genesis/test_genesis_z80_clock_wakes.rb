# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "tmpdir"
require "stringio"

# The Z80 runs an empty tick at each overflow of the FM chip's second timer in a Genesis game on its
# sound driver's timer, and the ticks are held to the interpreter's wake moments and to the
# overflows the emulator logged (Genesis::Z80WakeOrder). The 68000's player still makes the sound.
class TestGenesisZ80ClockWakes < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Score = VBlank::Audio::Score

  # The Z80 counts open loop, from the plan alone, so this holds only while the chip's timer is
  # exact: the core once made a timer period a sample short where a frame ended, and the run-outs
  # then fell early by a tick in about three hundred frames. Four hundred frames hold that.
  FRAMES = 400
  # The Z80 gets from the last store of the timer's start to the arrival it is watched at in 30
  # T-states (LD A,0 7; LD (nn),A 13; RET 10, the Zilog manual's lengths), each 15 of the console's
  # count.
  AFTER_START_WRITE_CYCLES = 30 * Runtime::ClockDriver::CYCLES_A_TSTATE
  FRAME_CYCLES = 262 * 3420
  # The chip is run in whole samples: it starts its timer on a sample of its own, so an overflow can
  # come a sample after the count puts it, as can the waits on the path to the timer's start
  # (Z80WakeOrder), and a status read can see a flag a little before the clock its overflow is
  # logged at.
  SAMPLE_CYCLES = 1008

  private def game
    tune = SoundMomentsGame.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        count = count + 1
        wait_vblank
      end
    end
  end

  private def program_of(game)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  Played = Data.define(:order, :wakes, :dropped, :blanks_read, :start_delay, :lines)

  private def played
    program = program_of(game)
    plan = Runtime::Wakes.plan_of(program)
    driver = Runtime::ClockDriver.program(plan)
    timeline = VBlank::IR::SoundTimeline.of(program)
    rom = Runtime::ClockDriver.with_clock_driver_built do
      VBlank.build("Z80CLK", console: :genesis, out: StringIO.new, err: StringIO.new, &game)
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        clock = Genesis::SoundClock.new(rom.built.code)
        line_seen = rom.built.code.fetch("rt_clock_driver_line_seen")
        core.watch_arrivals(clock.addresses + [line_seen])
        entry = driver.address_of(:wake_entry)
        returns = driver.address_of(:wake_return)
        core.watch_z80_arrivals([entry, returns, driver.address_of(:timer_started)])
        core.take_timer_overflows
        # Each frame's end: the blanks the 68000 has taken since the wakes' clock started, and the
        # count the Z80 holds in its own memory (a byte, so it comes round).
        blanks_read = []
        line_seen_at = nil
        FRAMES.times do
          core.run_frame
          dropped, records = core.take_arrivals
          line_seen_at = records.find { |address, _| address == line_seen }&.last || line_seen_at
          clock.read(dropped, records.reject { |address, _| address == line_seen })
          blanks_read << [clock.blank_cycles.size & 0xFF, core.z80_ram_read8(Runtime::ClockDriver::BLANKS)] unless clock.counted_arrivals.empty?
        end
        z80_dropped, z80 = core.take_z80_arrivals
        started = z80.find { |address, _| address == driver.address_of(:timer_started) }
        overflow_dropped, log = core.take_timer_overflows
        arrivals = z80.reject { |address, _| address == driver.address_of(:timer_started) }.map do |address, cycle|
          Genesis::Z80WakeOrder::Arrival.new(address == entry ? :wake : :wake_returns, cycle)
        end
        overflows = log.select { |timer, _| timer == :b }.map(&:last)
        blank_one = clock.counted_arrivals.first.cycle
        origin = blank_one - FRAME_CYCLES
        moments = (1..overflows.size).map { |number| origin + timeline.timer_wake(number) }
        kept = overflows.size - 1
        order = Genesis::Z80WakeOrder.new(moments: moments.first(kept), overflows: overflows.first(kept), arrivals: arrivals,
                                          blanks: [], records_missed: z80_dropped + overflow_dropped,
                                          entered_early_by: SAMPLE_CYCLES, late_by_up_to: SAMPLE_CYCLES + Runtime::ClockDriver::START_WAIT_CYCLES_MOST)
        Played.new(order: order, wakes: arrivals.count { |arrival| arrival.kind == :wake }, dropped: z80_dropped + overflow_dropped, blanks_read: blanks_read,
                   start_delay: started.last - line_seen_at - AFTER_START_WRITE_CYCLES,
                   lines: core.z80_ram_read8(Runtime::ClockDriver::LINES) - Runtime::Wakes::BLANK_COUNTER)
      ensure
        core.destroy
      end
    end
  end

  # The 68000 bumps a byte of the Z80's memory first thing in each vertical interrupt, the Z80's
  # count of blanks.
  def test_the_z80_holds_the_count_of_blanks_the_68000_took
    run = played

    assert_operator run.blanks_read.size, :>, FRAMES - 10
    assert_equal run.blanks_read.map(&:first), run.blanks_read.map(&:last)
  end

  # The delay the program counts from the go-ahead to the timer's start (START_DELAY_CYCLES, worked
  # out from the instructions' lengths, and the loop's turn for each line) is no more than the time
  # it took, and the time it took is no more than the waits on the path add
  # (START_WAIT_CYCLES_MOST).
  def test_the_timer_starts_no_sooner_than_the_counted_delay_and_by_no_more_than_its_waits_after
    run = played
    counted = Runtime::ClockDriver::START_DELAY_CYCLES + (run.lines * Runtime::ClockDriver::LOOP_TSTATES * Runtime::ClockDriver::CYCLES_A_TSTATE)

    assert_operator run.lines, :positive?
    assert_operator run.start_delay, :>=, counted
    assert_operator run.start_delay, :<, counted + Runtime::ClockDriver::START_WAIT_CYCLES_MOST
  end

  def test_the_z80_enters_each_wake_after_its_overflow_and_before_the_next
    run = played

    assert_operator run.wakes, :>=, 20, "the Z80 ran an empty tick for each overflow"
    assert_nil run.order.difference
  end
end
