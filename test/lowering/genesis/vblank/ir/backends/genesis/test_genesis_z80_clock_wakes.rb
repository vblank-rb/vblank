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
  # then drifted early by a sample each time, which showed at the wake of frame 56. Four hundred
  # frames hold that fixed.
  FRAMES = 400
  # The Z80 gets from the last store of the timer's start to the arrival it is watched at in 30
  # T-states (LD A,0 7; LD (nn),A 13; RET 10, the Zilog manual's lengths), each 15 of the console's
  # count.
  AFTER_START_WRITE_CYCLES = 30 * Runtime::ClockDriver::CYCLES_A_TSTATE
  FRAME_LINES = 262
  FRAME_CYCLES = FRAME_LINES * 3420
  # The chip is run in whole samples: it starts its timer on a sample of its own, so an overflow can
  # come a sample after the count puts it, as can the waits on the path to the timer's start
  # (Z80WakeOrder), and a status read can see a flag a little before the clock its overflow is
  # logged at.
  SAMPLE_CYCLES = 1008

  private def game(wakes_a_second = SoundMomentsGame::WAKES)
    tune = SoundMomentsGame.tune(ticks_per_beat: 9)
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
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

  Played = Data.define(:order, :wakes, :dropped, :blanks_read, :start_delay, :lines, :loop_ticks, :blank_one, :line_seen_at, :start, :late, :write_end, :first_look_at)

  private def played(begin_pad_nops: 0, wakes_a_second: SoundMomentsGame::WAKES, frames: FRAMES,
                     start_delay_cycles: Runtime::ClockDriver::START_DELAY_CYCLES, start_stall_tstates: 0)
    game = game(wakes_a_second)
    program = program_of(game)
    plan = Runtime::Wakes.plan_of(program)
    driver = Runtime::ClockDriver.with_clock_driver_built(start_stall_tstates: start_stall_tstates) { Runtime::ClockDriver.program(plan) }
    timeline = VBlank::IR::SoundTimeline.of(program)
    rom = Runtime::ClockDriver.with_clock_driver_built(begin_pad_nops: begin_pad_nops, start_delay_cycles: start_delay_cycles, start_stall_tstates: start_stall_tstates) do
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
        core.watch_z80_arrivals([entry, returns, driver.address_of(:timer_started), driver.address_of(:first_poll)])
        core.take_timer_overflows
        # Each frame's end: the blanks the 68000 has taken since the wakes' clock started, and the
        # count the Z80 holds in its own memory (a byte, so it comes round).
        blanks_read = []
        line_seen_at = nil
        frames.times do
          core.run_frame
          dropped, records = core.take_arrivals
          line_seen_at = records.find { |address, _| address == line_seen }&.last || line_seen_at
          clock.read(dropped, records.reject { |address, _| address == line_seen })
          blanks_read << [clock.blank_cycles.size & 0xFF, core.z80_ram_read8(Runtime::ClockDriver::BLANKS)] unless clock.counted_arrivals.empty?
        end
        z80_dropped, z80 = core.take_z80_arrivals
        started = z80.find { |address, _| address == driver.address_of(:timer_started) }
        overflow_dropped, log = core.take_timer_overflows
        first_look_at = z80.find { |address, _| address == driver.address_of(:first_poll) }&.last
        arrivals = z80.reject { |address, _| [driver.address_of(:timer_started), driver.address_of(:first_poll)].include?(address) }.map do |address, cycle|
          Genesis::Z80WakeOrder::Arrival.new(address == entry ? :wake : :wake_returns, cycle)
        end
        # The first run-out is the one tick the Z80 starts and throws away to line up with the chip.
        overflows = log.select { |timer, _| timer == :b }.map(&:last).drop(1)
        blank_one = clock.counted_arrivals.first.cycle
        origin = blank_one - FRAME_CYCLES
        moments = (1..overflows.size).map { |number| origin + timeline.timer_wake(number) }
        kept = overflows.size - 1
        first_ticks = core.z80_ram_read8(Runtime::ClockDriver::FIRST_TICKS)
        loop_ticks = core.z80_ram_read8(Runtime::ClockDriver::ELAPSED) -
                     Runtime::ClockDriver.frame_and_start_delay.divmod(Genesis::TimerBSchedule::TICK_CYCLES).first
        write_ends = started.last - AFTER_START_WRITE_CYCLES
        two_bytes = ->(place) { core.z80_ram_read8(place) | (core.z80_ram_read8(place + 1) << 8) }
        first_remainder = two_bytes.(Runtime::ClockDriver::FIRST_REMAINDER)
        order = Genesis::Z80WakeOrder.new(moments: moments.first(kept), overflows: overflows.first(kept), arrivals: arrivals,
                                          blanks: [], records_missed: z80_dropped + overflow_dropped,
                                          entered_early_by: SAMPLE_CYCLES, late_by: Runtime::ClockDriver::START_LATE_CYCLES,
                                          first_remainder: first_remainder)
        start = Genesis::Z80Start.new(Genesis::Z80Start::Facts.new(
                                        line_seen: line_seen_at, write_end: write_ends, blank_arrival: blank_one, first_moment: moments.first,
                                        counter_byte: core.z80_ram_read8(Runtime::ClockDriver::LINES),
                                        loop_ticks: loop_ticks, first_ticks: first_ticks,
                                        waited: two_bytes.(Runtime::ClockDriver::FIRST_WAITED), first_remainder: first_remainder
                                      ))
        Played.new(start: start.difference, order: order, late: overflows.first(kept).zip(moments).map { |overflow, moment| overflow - moment }, wakes: arrivals.count { |arrival| arrival.kind == :wake }, dropped: z80_dropped + overflow_dropped, blanks_read: blanks_read,
                   start_delay: started.last - line_seen_at - AFTER_START_WRITE_CYCLES,
                   lines: core.z80_ram_read8(Runtime::ClockDriver::LINES) - Runtime::Wakes::BLANK_COUNTER,
                   blank_one: blank_one, line_seen_at: line_seen_at,
                   loop_ticks: loop_ticks, write_end: write_ends, first_look_at: first_look_at)
      ensure
        core.destroy
      end
    end
  end

  # A test file's tests play in threads of one process, so one build turning the clock driver on or
  # off must not change what another build is making at the time.
  def test_a_build_in_another_thread_leaves_this_threads_clock_driver_as_it_was
    first_in = Queue.new
    second_in = Queue.new
    first_out = Queue.new
    first = Thread.new do
      Runtime::ClockDriver.with_clock_driver_built do
        first_in << true
        second_in.pop
      end
      first_out << true
    end
    first_in.pop
    wanted = Runtime::ClockDriver.with_clock_driver_built do
      second_in << true
      first_out.pop
      Runtime::ClockDriver.wanted?
    end
    first.join

    assert wanted, "another thread's build switched the clock driver off for this one"
  end

  # The 68000 bumps a byte of the Z80's memory first thing in each vertical interrupt, the Z80's
  # count of blanks.
  def test_the_z80_holds_the_count_of_blanks_the_68000_took
    run = played

    assert_operator run.blanks_read.size, :>, FRAMES - 10
    assert_equal run.blanks_read.map(&:first), run.blanks_read.map(&:last)
  end

  # From the first store of the 68000's go-ahead to the end of the Z80's write of the timer's start:
  # no sooner than the instructions' lengths say (Runtime::ClockDriver's START_TSTATES for the Z80,
  # M68K_STORE_CYCLES for the stores, and the loop's turn for each line gone by), and less than the
  # bus's release, the Z80's restart and the look of its wait later (START_WINDOW_CYCLES), wherever
  # in the blank the 68000 starts the clock. The window is narrower than a chip sample, so a start a
  # sample off the count is outside it on one side or the other.
  def test_the_timer_starts_inside_the_window_the_instruction_lengths_give
    [0, 1, 2, 5, 131, 1200, 1800, 2400, 3000, 3900].each do |pad|
      run = played(begin_pad_nops: pad, frames: 20)
      late = run.start_delay - counted_delay(run)

      assert_operator late, :>=, 0, "pad #{pad}: the timer started #{-late} cycles before the lengths say"
      assert_operator late, :<, Runtime::ClockDriver::START_WINDOW_CYCLES, "pad #{pad}: the timer started #{late} cycles after the lengths say"
      assert_nil run.start, "pad #{pad}"
    end
    assert_operator Runtime::ClockDriver::START_WINDOW_CYCLES, :<, SAMPLE_CYCLES
  end

  # The go-ahead waits for the Z80 to have cleared its memory. A program of some lengths comes to
  # the go-ahead before the Z80 has done (the copy ends just before the blank the first pass ends
  # in), and a go-ahead the Z80 sees late is a start late by the rest of its clearing. Here the
  # Z80 spends a frame before it is ready, which is more than the game takes to come to its
  # go-ahead.
  def test_the_go_ahead_waits_for_a_z80_that_is_still_clearing_its_memory
    frame_tstates = Runtime::ClockDriver::FRAME_CYCLES / Runtime::ClockDriver::CYCLES_A_TSTATE
    run = played(frames: 20, start_stall_tstates: frame_tstates)
    late = run.start_delay - counted_delay(run)

    assert_operator late, :>=, 0, "the timer started #{-late} cycles before the lengths say"
    assert_operator late, :<, Runtime::ClockDriver::START_WINDOW_CYCLES, "the timer started #{late} cycles after the lengths say"
    assert_nil run.start
  end

  # The Z80's first look at the timer's flag begins where the instruction lengths say, from the end
  # of the write that started the timer: the return, the two loads and then the look itself
  # (Runtime::ClockDriver::Z80_FIRST_LOOK_TSTATES is to where the chip is read, a look's last
  # memory cycle later). The count of the first wake is taken from that look, so a look the count
  # puts early counts every first wake early with it, which is the lateness a program of some
  # lengths showed (an overflow past a tick and the start's lateness after its wake's moment).
  def test_the_first_look_at_the_flag_is_where_the_instruction_lengths_put_it
    run = played(frames: 20)
    look = Runtime::ClockDriver::Z80_FIRST_LOOK_TSTATES - (13 - Runtime::ClockDriver::Z80_MEMORY_WRITE_TSTATES)

    assert_equal look * Runtime::ClockDriver::CYCLES_A_TSTATE, run.first_look_at - run.write_end
  end

  # A delay the Z80 counts to the timer's start is held to the instruction lengths the checker
  # counts from: a chip sample too long or too short is a start the count names (the cycles the
  # first overflow falls past the wake, or the ticks, are not those of the time counted), though
  # every overflow still comes inside the window the start's lateness allows.
  def test_a_delay_counted_a_chip_sample_out_is_named_by_the_start_check
    [SAMPLE_CYCLES, -SAMPLE_CYCLES].each do |off|
      run = played(frames: 120, start_delay_cycles: Runtime::ClockDriver::START_DELAY_CYCLES + off)

      assert_match(/the Z80 (kept \d+ cycles|loaded the timer for \d+ ticks)/, run.start, "delay #{off}")
    end
  end

  # A delay a whole tick out puts the first overflow, and every one after it, a tick early or a
  # tick late: the order check names the wake, whichever way.
  def test_a_delay_counted_a_whole_tick_out_is_named_by_the_order_check
    tick = Genesis::TimerBSchedule::TICK_CYCLES
    early = played(frames: 120, start_delay_cycles: Runtime::ClockDriver::START_DELAY_CYCLES + tick)
    late = played(frames: 120, start_delay_cycles: Runtime::ClockDriver::START_DELAY_CYCLES - tick)

    assert_match(/the timer ran out for wake \d+ .*before its moment/, early.order.difference)
    assert_match(/the timer ran out for wake \d+ .*after its moment/, late.order.difference)
  end

  # Each overflow comes at or after its wake's moment and less than a tick and START_LATE_CYCLES
  # after it, measured on each wake of a run on several rates, the first included. The overflows
  # past the first used to come one to two ticks late, as the Z80 counted the first to have come
  # fifteen chip samples early.
  def test_every_overflow_comes_between_its_moment_and_a_tick_and_the_start_lateness_after_it
    tick = Genesis::TimerBSchedule::TICK_CYCLES
    [[0, SoundMomentsGame::WAKES], [300, SoundMomentsGame::WAKES], [32 * NOPS_A_LINE, 20]].each do |pad, rate|
      run = played(frames: 120, begin_pad_nops: pad, wakes_a_second: rate)

      assert_operator run.late.size, :>=, 15
      assert_operator run.late.min, :>=, 0, "pad #{pad}: an overflow came before its wake's moment"
      assert_operator run.late.max, :<, tick + Runtime::ClockDriver::START_LATE_CYCLES, "pad #{pad}: an overflow came #{run.late.max.round} after its wake's moment"
      assert_operator run.late.max, :>, tick, "pad #{pad}: the overflows spread over the whole tick, so a wake a tick late would show"
    end
  end

  private def counted_delay(run)
    (Runtime::ClockDriver::M68K_STORE_CYCLES * 7) +
      (Runtime::ClockDriver::START_TSTATES * Runtime::ClockDriver::CYCLES_A_TSTATE) +
      (counted_lines(run.lines) * Runtime::ClockDriver::LOOP_TSTATES * Runtime::ClockDriver::CYCLES_A_TSTATE) +
      (run.loop_ticks * Runtime::ClockDriver::TICK_TURN_EXTRA_TSTATES * Runtime::ClockDriver::CYCLES_A_TSTATE)
  end

  # The lines gone by since the blank began, from the counter's lines past $E0 as the 68000 left it.
  private def counted_lines(from_counter)
    return from_counter + FRAME_LINES if from_counter.negative?

    from_counter > 10 ? from_counter + 6 : from_counter
  end

  # About a line of the 68000's time (3420 cycles of the console, a NOP 28).
  NOPS_A_LINE = 3420 / 28

  # The video chip's counter in a 224-line picture runs $E0 to $EA through the first lines of the
  # blank, then jumps back to $E5 and runs on to $FF (plutiedev's page on the counter): a start that
  # comes after the jump reads a counter that is six lines short of the lines gone by.
  def test_the_wakes_are_on_plan_when_the_clock_starts_after_the_counters_jump
    run = played(begin_pad_nops: 9 * NOPS_A_LINE)

    assert_operator run.lines, :>, 10, "the start comes after the counter's jump"
    assert_operator run.wakes, :>=, 20
    assert_nil run.order.difference
  end

  def test_the_wakes_are_on_plan_when_the_clock_starts_past_the_end_of_the_blank
    # A slow driver, whose first wake is a good many frames after the start, so the clock can start
    # well into the next picture.
    run = played(begin_pad_nops: 32 * NOPS_A_LINE, wakes_a_second: 20)

    assert_operator run.lines, :<, 0, "the start comes in the picture after the blank"

    assert_operator run.wakes, :>=, 20
    assert_nil run.order.difference
  end

  def test_the_z80_enters_each_wake_after_its_overflow_and_before_the_next
    run = played

    assert_operator run.wakes, :>=, 20, "the Z80 ran an empty tick for each overflow"
    assert_nil run.order.difference
  end
end
