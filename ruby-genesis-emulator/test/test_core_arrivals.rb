# frozen_string_literal: true

require_relative "test_helper"

# The probe patch's clock: where the 68000 reached a watched instruction and when each write to the sound
# chips was made, both on one count that runs on across frames.
class TestCoreArrivals < Minitest::Test
  include HandMadeCartridge
  extend HandMadeCartridge

  # The PSG's port (byte writes at $C00011).
  PSG_PORT = 0xC00011

  # NOP at $0200, a byte written to the PSG, and back to the NOP for ever: each turn of the loop is one
  # arrival at $0200 and one write after it.
  LOOP_HEAD = 0x200
  CODE = [0x4E, 0x71, *move_byte(0x9F, PSG_PORT), 0x60, 0xF4].freeze

  # The core's count of a frame of the picture: 262 lines of 3420.
  FRAME_CLOCK = 262 * 3420

  def setup
    @dir = Dir.mktmpdir
    @core = RubyGenesisEmulator::Core.new(HandMadeCartridge.write(@dir, CODE))
    @core.take_sound_writes # starts the log
    @core.watch_arrivals([LOOP_HEAD])
    3.times { @core.run_frame }
    @dropped, @arrivals = @core.take_arrivals
    _, @writes = @core.take_sound_writes(timed: true)
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  def test_every_turn_of_the_loop_is_an_arrival_at_its_first_instruction
    assert_equal 0, @dropped
    assert_operator @arrivals.size, :>, 1000
    assert_equal [LOOP_HEAD], @arrivals.map(&:first).uniq
  end

  def test_the_clock_runs_on_across_frames
    clocks = @arrivals.map(&:last)
    assert_equal clocks.sort.uniq, clocks
    assert_operator clocks.last, :>, 2 * FRAME_CLOCK
    assert_operator clocks.first, :<, FRAME_CLOCK
  end

  def test_each_sound_write_is_stamped_between_the_arrivals_of_its_own_turn
    assert_equal @arrivals.size, @writes.size
    @writes.zip(@arrivals, @arrivals.drop(1)).each_with_index do |((chip, _register, value, clock), (_, turn_begins), (_, next_turn)), turn|
      assert_equal [:psg, 0x9F], [chip, value]
      assert_operator clock, :>, turn_begins, "write #{turn}"
      assert_operator clock, :<, next_turn, "write #{turn}" if next_turn
    end
  end

  # The sound processor runs in chunks of a line, behind the 68000, so a write it makes is stamped with
  # its own clock (Z80.cycles), not the 68000's. The Z80's loop here writes the PSG once every 22
  # T-states (330 of the core's counts); stamped with the 68000's clock, a line's writes would all
  # carry one value.
  Z80_LOOP = [0x21, 0x11, 0x7F, 0x36, 0x9F, 0x18, 0xFC].freeze # LD HL,$7F11; LD (HL),$9F; JR back
  # The JR jumps back to the second instruction ($FC is -4: from the byte after the JR, three
  # bytes back), so a turn is LD (HL),n (10 T-states) and JR (12 T-states): 22 T-states
  # (Zilog Z80 manual, instruction timings). The write goes to the PSG through the 68000's bus
  # ($7F11 is the video chip's window), where the core makes the Z80 wait 3 T-states on average
  # (z80_request_68k_bus_access in Genesis Plus GX's memz80.c, "average Z80 wait-states when
  # accessing 68k bus"; the console's measured figure is in the Sega Genesis technical overview
  # notes it cites). The Z80 runs on the master clock divided by 15 (3.58 MHz against 53.69 MHz),
  # and the core counts the master clock (a line of 228 T-states is 3420), so one turn is
  # (10 + 12 + 3) * 15 = 375 counts. Without the wait it would be 330.
  Z80_TURN_CLOCK = (10 + 12 + 3) * 15
  BUS_REQUEST = 0xA11100
  Z80_RESET = 0xA11200

  def test_a_write_the_sound_processor_makes_carries_its_own_clock
    code = [*move_word(0x0100, BUS_REQUEST), *move_word(0, Z80_RESET), *move_word(0x0100, Z80_RESET)]
    code += Z80_LOOP.each_with_index.flat_map { |byte, at| move_byte(byte, 0xA00000 + at) }
    code += [*move_word(0, BUS_REQUEST), 0x60, 0xFE]
    core = RubyGenesisEmulator::Core.new(HandMadeCartridge.write(@dir, code))
    core.take_sound_writes
    2.times { core.run_frame }
    clocks = core.take_sound_writes(timed: true).last.map(&:last)

    assert_operator clocks.size, :>, 100
    gaps = clocks.each_cons(2).map { |before, after| after - before }
    assert_empty gaps.reject { |gap| gap == Z80_TURN_CLOCK }.first(3)
    core.destroy
  end

  def test_an_address_not_watched_is_not_an_arrival
    core = RubyGenesisEmulator::Core.new(HandMadeCartridge.write(@dir, CODE))
    core.watch_arrivals([LOOP_HEAD + 2])
    core.run_frame
    assert_equal [LOOP_HEAD + 2], core.take_arrivals.last.map(&:first).uniq
    core.destroy
  end
end
