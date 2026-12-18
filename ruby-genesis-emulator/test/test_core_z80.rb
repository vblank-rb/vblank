# frozen_string_literal: true

require_relative "test_helper"

# The probe patch's view of the sound processor (the Z80) and of the FM chip's two timers: where the Z80 reached
# a watched instruction, each time a timer's counter ran out, and the Z80's own RAM, all on the one clock the
# 68000's arrivals use.
class TestCoreZ80 < Minitest::Test
  include HandMadeCartridge
  extend HandMadeCartridge

  BUS_REQUEST = 0xA11100
  Z80_RESET = 0xA11200
  Z80_RAM_AT = 0xA00000

  # The core's count of the FM chip's sample: the chip makes one every 144 cycles of its own clock, which is
  # the 68000's clock (the Z80 and the chip are driven from the same master crystal: the 68000 at a seventh of
  # it), and the core counts seven to a cycle of that clock, so 144 * 7 (Sega's Mega Drive hardware manual,
  # "Sound": the FM chip's sampling period; plutiedev's YM2612 page for the timers).
  SAMPLE_CLOCK = 144 * 7
  FRAME_CLOCK = 262 * 3420

  # Timer B counts once every 16 samples (plutiedev, "YM2612 timers": Timer B ticks every 16 samples, Timer A once
  # every sample) and runs out after 256 - N ticks for the number N written to register $26. Timer A runs out
  # after 1024 - N samples for the 10-bit number N written to registers $24 (its top 8 bits) and $25 (its low 2).
  TIMER_B_TICK_CLOCK = 16 * SAMPLE_CLOCK

  # Timer B is set to 3 ticks (N = 253), and the Z80 notes this many flags before it stops the timer.
  #
  # Why 3 and not another number: where the Z80 reads the chip's status a little past the end of a frame (it
  # finishes its instruction after the frame's last cycle), the core runs the chip a sample past the frame and
  # then counts that sample again in the next frame, so a timer's period is a sample short once, across that
  # frame end. Timer B set to 2, 4, 5 or 6 ticks and polled by this program does it at the first frame end, as the
  # core's own clock goes. The log reports what the core did, and 3 ticks is a period it does not do it in.
  TIMER_B_TICKS = 3
  FLAGS_NOTED = 40

  # Where the Z80's program notes a flag, and where it keeps its counts (all in the Z80's own RAM, which the
  # Z80 sees from $0000 and the 68000 from $A00000).
  FLAG_NOTED_AT = 0x23
  MARKER_AT = 0x100
  COUNT_AT = 0x101
  STOP_AFTER_AT = 0x102

  # The Z80's program, by hand (Zilog Z80 manual for the opcodes; the FM chip's ports are at $4000 to $4003
  # as the Z80 sees them, the first part's address port at $4000 and its data port at $4001):
  def self.timer_b_program(ticks)
    [
    0x3E, 0x26,             # 0000 LD A,$26         Timer B's register
    0x32, 0x00, 0x40,       # 0002 LD ($4000),A     the chip's address port
    0x3E, 256 - ticks,      # 0005 LD A,N        ticks before it runs out, counted up from N to 256
    0x32, 0x01, 0x40,       # 0007 LD ($4001),A     the chip's data port
    0x3E, 0x27,             # 000A LD A,$27         the timer control register
    0x32, 0x00, 0x40,       # 000C LD ($4000),A
    0x3E, 0x0A,             # 000F LD A,$0A         load Timer B (bit 1) and let it show its flag (bit 3)
    0x32, 0x01, 0x40,       # 0011 LD ($4001),A
    0x3E, 0x5A,             # 0014 LD A,$5A         a byte for the 68000's side to find in RAM
    0x32, MARKER_AT & 0xFF, MARKER_AT >> 8, # 0016 LD ($0100),A
    0x21, COUNT_AT & 0xFF, COUNT_AT >> 8,   # 0019 LD HL,$0101     the count of flags noted
    0x3A, 0x00, 0x40,       # 001C poll: LD A,($4000)   the chip's status
    0xE6, 0x02,             # 001F AND 2            Timer B's flag
    0x28, 0xF9,             # 0021 JR Z,poll        none yet
    0x3E, 0x27,             # 0023 LD A,$27         (FLAG_NOTED_AT: a flag seen)
    0x32, 0x00, 0x40,       # 0025 LD ($4000),A
    0x3E, 0x2A,             # 0028 LD A,$2A         clear Timer B's flag (bit 5), keeping it loaded and shown
    0x32, 0x01, 0x40,       # 002A LD ($4001),A
    0x34,                   # 002D INC (HL)         one more flag noted
    0x3A, STOP_AFTER_AT & 0xFF, STOP_AFTER_AT >> 8, # 002E LD A,($0102)  how many to note, put there by the test
    0xBE,                   # 0031 CP (HL)
    0x20, 0xE8,             # 0032 JR NZ,poll       not that many yet
    0x3E, 0x27,             # 0034 LD A,$27
    0x32, 0x00, 0x40,       # 0036 LD ($4000),A
    0xAF,                   # 0039 XOR A            stop both timers, so nothing runs out after the last flag
    0x32, 0x01, 0x40,       # 003A LD ($4001),A
    0x18, 0xFE              # 003D JR $             wait for ever
    ].freeze
  end

  Z80_TIMER_B_PROGRAM = timer_b_program(TIMER_B_TICKS)

  # The Z80's program for Timer A, set to run out after +ticks+ samples (a number from 1 to 1023, N = 1024 - ticks).
  def self.timer_a_program(ticks)
    n = 1024 - ticks
    [
      0x3E, 0x24,             # 0000 LD A,$24         Timer A's top 8 bits
      0x32, 0x00, 0x40,       # 0002 LD ($4000),A
      0x3E, n >> 2,           # 0005 LD A,N >> 2
      0x32, 0x01, 0x40,       # 0007 LD ($4001),A
      0x3E, 0x25,             # 000A LD A,$25         its low 2 bits
      0x32, 0x00, 0x40,       # 000C LD ($4000),A
      0x3E, n & 3,            # 000F LD A,N & 3
      0x32, 0x01, 0x40,       # 0011 LD ($4001),A
      0x3E, 0x27,             # 0014 LD A,$27
      0x32, 0x00, 0x40,       # 0016 LD ($4000),A
      0x3E, 0x01,             # 0019 LD A,$01         load Timer A (bit 0), its flag not shown
      0x32, 0x01, 0x40,       # 001B LD ($4001),A
      0x18, 0xFE              # 001E JR $
    ].freeze
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  # The 68000 starts the Z80 on +program+: asks for the bus, resets the Z80, writes the program into its RAM, lets
  # the Z80 go and gives the bus back, then loops (the same steps as test_core_arrivals.rb's Z80 test).
  def core_playing(program)
    code = [*move_word(0x0100, BUS_REQUEST), *move_word(0, Z80_RESET), *move_word(0x0100, Z80_RESET)]
    code += program.each_with_index.flat_map { |byte, at| move_byte(byte, Z80_RAM_AT + at) }
    code += [*move_word(0, BUS_REQUEST), 0x60, 0xFE]
    RubyGenesisEmulator::Core.new(HandMadeCartridge.write(@dir, code))
  end

  def play_timer_b_program(program = Z80_TIMER_B_PROGRAM)
    @core = core_playing(program)
    @core.take_timer_overflows # starts the log
    @core.watch_z80_arrivals([FLAG_NOTED_AT])
    @core.z80_ram_write8(STOP_AFTER_AT, FLAGS_NOTED)
    20.times { @core.run_frame }
    @overflows_dropped, @overflows = @core.take_timer_overflows
    @arrivals_dropped, @arrivals = @core.take_z80_arrivals
  end

  def test_the_z80_reaches_its_watched_instruction_once_for_each_timer_b_flag
    play_timer_b_program
    assert_equal [0, 0], [@overflows_dropped, @arrivals_dropped]
    assert_equal [:b], @overflows.map(&:first).uniq
    assert_equal FLAGS_NOTED, @overflows.size
    assert_equal FLAGS_NOTED, @arrivals.size
    assert_equal [FLAG_NOTED_AT], @arrivals.map(&:first).uniq
  end

  def test_timer_b_runs_out_a_whole_period_after_the_last_exactly
    play_timer_b_program
    gaps = @overflows.map(&:last).each_cons(2).map { |before, after| after - before }
    assert_equal [TIMER_B_TICKS * TIMER_B_TICK_CLOCK], gaps.uniq
  end

  # A real chip's Timer B counts the wraps of a divide-by-16 prescaler that runs on every sample and is never
  # cleared by a load (Nuked-OPN2, OPN2_DoTimerB: timer_b_subcnt), so a load at any phase of it gives a first period
  # from 0 to 15 samples short of N * 16 and every period after it exact. The program is started late by a few
  # NOPs (60 cycles each, so a sample is about seventeen) so its load falls at different phases.
  def test_timer_bs_first_period_is_short_by_the_prescalers_phase_and_the_wraps_are_on_a_grid
    ticks = 3
    period = ticks * TIMER_B_TICK_CLOCK
    runs = (0..36).step(3).map do |pad|
      @core&.destroy
      @core = core_playing([0x00] * pad + self.class.timer_b_program(ticks))
      @core.take_timer_overflows
      @core.watch_z80_arrivals([0x14 + pad]) # the instruction after the one that loads the timer
      @core.z80_ram_write8(STOP_AFTER_AT, 8)
      4.times { @core.run_frame }
      _, overflows = @core.take_timer_overflows
      _, arrivals = @core.take_z80_arrivals
      { loaded_at: arrivals.first.last, runs_out: overflows.map(&:last) }
    end

    first_periods = runs.map { |run| run[:runs_out].first - run[:loaded_at] }
    assert_operator first_periods.max, :<=, period + SAMPLE_CLOCK, "the first period is at most a sample past N * 16"
    assert_operator first_periods.min, :>=, period - (16 * SAMPLE_CLOCK), "and at least 15 samples short of it"
    assert_operator first_periods.min, :<=, period - (8 * SAMPLE_CLOCK), "and some load fell late in the prescaler's turn"
    assert_equal [period], runs.flat_map { |run| run[:runs_out].each_cons(2).map { |a, b| b - a } }.uniq
    assert_equal 1, runs.map { |run| run[:runs_out].first % TIMER_B_TICK_CLOCK }.uniq.size, "the wraps are on one grid"
  end

  # A real chip runs once per sample whatever the processors do at a frame's end, so a timer's period is the same
  # every time. Timer B at 2, 4, 5 and 6 ticks is polled by this program just past a frame end, where the core
  # ran the chip a sample past the frame and then ran that sample again in the next frame.
  def test_timer_b_period_is_the_same_across_every_frame_end
    [2, 4, 5, 6].each do |ticks|
      @core&.destroy
      play_timer_b_program(self.class.timer_b_program(ticks))
      gaps = @overflows.map(&:last).each_cons(2).map { |before, after| after - before }
      assert_equal [ticks * TIMER_B_TICK_CLOCK], gaps.uniq, "Timer B set to #{ticks} ticks"
    end
  end

  # A state saved just past a frame end, where the core kept the sample the Z80's read ran past the frame
  # for the next frame, holds the chip's clock with that sample counted as run. Loaded again, the run plays
  # on as the one it was saved from did: no sample is run twice, nor dropped, so each timer's overflows come
  # at the same clocks. (A state of the first frame end of each count, where the core does it.)
  def test_a_state_loaded_after_a_frame_end_plays_on_as_the_run_it_was_saved_from
    [2, 4, 5, 6].product([1, 2, 3]).each do |ticks, saved_after|
      @core&.destroy
      @core = core_playing(self.class.timer_b_program(ticks))
      @core.z80_ram_write8(STOP_AFTER_AT, 255) # the most the Z80's count holds: enough for the frames below
      saved_after.times { @core.run_frame }
      state = @core.serialize
      @core.take_timer_overflows
      5.times { @core.run_frame }
      _, played_on = @core.take_timer_overflows
      assert @core.unserialize(state)
      @core.take_timer_overflows
      5.times { @core.run_frame }
      _, played_again = @core.take_timer_overflows

      # The log's clock goes on counting frames across a load, so each run-out is held to its place in its frame.
      in_frame = ->(log) { log.map { |timer, clock| [timer, clock % FRAME_CLOCK] } }

      assert_operator played_on.size, :>, 3, "Timer B set to #{ticks} ticks, saved after frame #{saved_after}"
      assert_equal in_frame.(played_on), in_frame.(played_again),
                   "Timer B set to #{ticks} ticks, saved after frame #{saved_after}"
    end
  end

  # The chip is run up to the sample the Z80 reads its status in, a sample being whole to it: a read part-way
  # through the sample in which the counter runs out sees the flag, so an arrival is no more than a sample
  # before its overflow, and it comes before the next overflow, the loop being far shorter than a period.
  def test_each_arrival_is_in_step_with_its_own_overflow
    play_timer_b_program
    overflow_clocks = @overflows.map(&:last)
    @arrivals.map(&:last).each_with_index do |arrival, n|
      assert_operator arrival, :>, overflow_clocks[n] - SAMPLE_CLOCK, "flag #{n}"
      assert_operator arrival, :<, overflow_clocks[n + 1], "flag #{n}" if overflow_clocks[n + 1]
    end
  end

  def test_the_z80s_own_ram_reads_back_what_it_wrote_and_what_ruby_wrote
    play_timer_b_program
    assert_equal 0x5A, @core.z80_ram_read8(MARKER_AT)
    assert_equal FLAGS_NOTED, @core.z80_ram_read8(COUNT_AT)
    assert_equal FLAGS_NOTED, @core.z80_ram_read8(STOP_AFTER_AT)
    assert_equal RubyGenesisEmulator::Core::Z80_RAM_BYTES, @core.z80_ram.bytesize
    assert_equal Z80_TIMER_B_PROGRAM.first(4), @core.z80_ram.byteslice(0, 4).bytes
  end

  def test_timer_a_runs_out_once_in_1024_minus_n_samples
    @core = core_playing(self.class.timer_a_program(24))
    @core.take_timer_overflows
    2.times { @core.run_frame }
    dropped, overflows = @core.take_timer_overflows
    gaps = overflows.map(&:last).each_cons(2).map { |before, after| after - before }

    assert_equal 0, dropped
    assert_equal [:a], overflows.map(&:first).uniq
    assert_operator overflows.size, :>, 10
    assert_equal [(1024 - 1000) * SAMPLE_CLOCK], gaps.uniq
  end

  def test_a_run_that_never_asks_logs_nothing
    @core = core_playing(Z80_TIMER_B_PROGRAM)
    @core.z80_ram_write8(STOP_AFTER_AT, FLAGS_NOTED)
    3.times { @core.run_frame }
    assert_equal [0, []], @core.take_timer_overflows
    assert_equal [0, []], @core.take_z80_arrivals
  end

  # A full record is read by the caller as a count of what it could not keep, never as a short list. Timer A at
  # its fastest runs out every sample, a frame being 262 lines of 3420 over 1008 a sample, so a million
  # overflows are made in about 1200 frames.
  def test_a_record_that_fills_says_how_many_overflows_it_dropped
    @core = core_playing(self.class.timer_a_program(1))
    @core.take_timer_overflows
    1300.times { @core.run_frame }
    dropped, overflows = @core.take_timer_overflows

    assert_equal 1 << 20, overflows.size
    assert_operator dropped, :>, 0
    assert_equal [0, []], @core.take_timer_overflows # asking empties the record and its count
  end

  # The Z80 loops on one instruction here (12 of its cycles a turn, so a few thousand turns a frame): a million
  # of them take a couple of hundred frames.
  def test_a_z80_record_that_fills_says_how_many_arrivals_it_dropped
    @core = core_playing([0x18, 0xFE]) # JR $
    @core.watch_z80_arrivals([0])
    260.times { @core.run_frame }
    dropped, arrivals = @core.take_z80_arrivals

    assert_equal 1 << 20, arrivals.size
    assert_operator dropped, :>, 0
    assert_equal [0, []], @core.take_z80_arrivals
  end

  # A Z80 read of the chip just past the end of a frame leaves a sample of the chip's time kept for the next
  # frame (the patch's fm_carry_cycles), which a saved state counts. A power cycle starts every chip over, so
  # that sample is gone: the console is the one a fresh cartridge makes, and it saves as the same state.
  # Timer B set to 2 ticks is one of the counts that read past the frame's end (see TIMER_B_TICKS).
  def test_a_power_cycle_leaves_no_fm_sample_carried_from_the_run_before
    @core = core_playing(self.class.timer_b_program(2))
    fresh = @core.serialize
    @core.run_frame
    @core.power_cycle

    again = @core.serialize
    differ = (0...fresh.bytesize).select { |at| fresh.getbyte(at) != again.getbyte(at) }

    assert_empty differ, "the state a power cycle leaves differs from a fresh console's at bytes #{differ.first(8)}"
  end
end
