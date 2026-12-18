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
  FRAME_CYCLES = 262 * 3420
  # The chip is run in whole samples: a status read can see a flag a little before the clock its
  # overflow is logged at.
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

  Played = Data.define(:order, :wakes, :dropped, :blanks_read)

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
        core.watch_arrivals(clock.addresses)
        entry = driver.address_of(:wake_entry)
        returns = driver.address_of(:wake_return)
        core.watch_z80_arrivals([entry, returns])
        core.take_timer_overflows
        # Each frame's end: the blanks the 68000 has taken since the wakes' clock started, and the
        # count the Z80 holds in its own memory (a byte, so it comes round).
        blanks_read = []
        FRAMES.times do
          core.run_frame
          clock.read(*core.take_arrivals)
          blanks_read << [clock.blank_cycles.size & 0xFF, core.z80_ram_read8(Runtime::ClockDriver::BLANKS)] unless clock.counted_arrivals.empty?
        end
        z80_dropped, z80 = core.take_z80_arrivals
        overflow_dropped, log = core.take_timer_overflows
        arrivals = z80.map do |address, cycle|
          Genesis::Z80WakeOrder::Arrival.new(address == entry ? :wake : :wake_returns, cycle)
        end
        overflows = log.select { |timer, _| timer == :b }.map(&:last)
        blank_one = clock.counted_arrivals.first.cycle
        origin = blank_one - FRAME_CYCLES
        moments = (1..overflows.size).map { |number| origin + timeline.timer_wake(number) }
        kept = overflows.size - 1
        order = Genesis::Z80WakeOrder.new(moments: moments.first(kept), overflows: overflows.first(kept), arrivals: arrivals,
                                          blanks: [], records_missed: z80_dropped + overflow_dropped,
                                          entered_early_by: SAMPLE_CYCLES)
        Played.new(order: order, wakes: arrivals.count { |arrival| arrival.kind == :wake }, dropped: z80_dropped + overflow_dropped, blanks_read: blanks_read)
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

  def test_the_z80_enters_each_wake_after_its_overflow_and_before_the_next
    run = played

    assert_operator run.wakes, :>=, 20, "the Z80 ran an empty tick for each overflow"
    assert_nil run.order.difference
  end
end
