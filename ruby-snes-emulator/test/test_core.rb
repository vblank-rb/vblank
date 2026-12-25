# frozen_string_literal: true

require_relative "test_helper"
require "weakref"

class TestCore < Minitest::Test
  # Native mode, the screen off, colour 0 set to pure red ($001F), $1234 stored in work RAM at
  # $0100, $A5 in video RAM's first word and $42 in the sprite table's first byte, the screen on
  # at full brightness, and round for ever. Each instruction's bytes are from the 65816's opcode
  # table.
  RED_BACKDROP = [
    0x78,             # SEI
    0x18,             # CLC
    0xFB,             # XCE          native mode
    0xA9, 0x80,       # LDA #$80
    0x8D, 0x00, 0x21, # STA $2100    INIDISP: screen off
    0x9C, 0x21, 0x21, # STZ $2121    CGADD: colour 0
    0xA9, 0x1F,       # LDA #$1F
    0x8D, 0x22, 0x21, # STA $2122    CGDATA low: red 31
    0x9C, 0x22, 0x21, # STZ $2122    CGDATA high
    0xA9, 0x34,       # LDA #$34
    0x8D, 0x00, 0x01, # STA $0100
    0xA9, 0x12,       # LDA #$12
    0x8D, 0x01, 0x01, # STA $0101
    0x9C, 0x16, 0x21, # STZ $2116    VMADDL
    0x9C, 0x17, 0x21, # STZ $2117    VMADDH
    0xA9, 0xA5,       # LDA #$A5
    0x8D, 0x18, 0x21, # STA $2118    VMDATAL
    0x9C, 0x02, 0x21, # STZ $2102    OAMADDL
    0x9C, 0x03, 0x21, # STZ $2103    OAMADDH
    0xA9, 0x42,       # LDA #$42
    0x8D, 0x04, 0x21, # STA $2104    OAMDATA: held in a latch until the odd byte comes
    0x8D, 0x04, 0x21, # STA $2104    OAMDATA: both bytes written
    0xA9, 0x0F,       # LDA #$0F
    0x8D, 0x00, 0x21, # STA $2100    INIDISP: screen on, full brightness
    0x80, 0xFE        # BRA -2
  ].freeze

  # The cartridge goes round its last line for ever, so nearly all of a frame's 262 lines of 1364
  # clocks are spent at one address, once the count has started.
  def test_the_processors_time_is_counted_by_address
    assert_empty @core.take_processor_time, "the first ask starts the count"

    2.times { @core.run_frame }
    spent = @core.take_processor_time.values.max

    assert_in_delta 262 * 1364 * 2, spent, 262 * 1364 * 2 * 0.1
  end

  # Native mode, then round for ever writing $5A to the second port to the sound unit ($2141).
  ASKS_THE_SOUND_UNIT = [
    0x78,             # SEI
    0x18,             # CLC
    0xFB,             # XCE          native mode
    0xA9, 0x5A,       # LDA #$5A
    0x8D, 0x41, 0x21, # STA $2141    APUIO1
    0x80, 0xF9        # BRA -7       back to the LDA
  ].freeze

  # The writes to the ports are listed, each with the 65816's master clocks and the S-DSP's clocks it
  # landed on, both running forward.
  def test_the_writes_to_the_sound_unit_are_listed_with_when
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, ASKS_THE_SOUND_UNIT))
      assert_equal [0, []], core.take_sound_writes, "the first ask starts the log"

      core.run_frame
      dropped, writes = core.take_sound_writes

      assert_equal 0, dropped
      refute_empty writes
      assert(writes.all? { |write| write.to == :port && write.address == 1 && write.value == 0x5A })
      assert_equal writes.map(&:master_clocks).sort, writes.map(&:master_clocks)
      assert_equal writes.map(&:dsp_clocks).sort, writes.map(&:dsp_clocks)
    ensure
      core&.destroy
    end
  end

  # Native mode, then $77 written once to the first port to the sound unit ($2140), and round for ever.
  ASKS_ONCE = [
    0x78,             # SEI
    0x18,             # CLC
    0xFB,             # XCE          native mode
    0xA9, 0x77,       # LDA #$77
    0x8D, 0x40, 0x21, # STA $2140    APUIO0
    0x80, 0xFE        # BRA -2
  ].freeze

  # The sound unit's own program sees a word the 65816 wrote to a port a few of its cycles after the
  # write, and the two moments are listed: the write by #take_sound_writes and the read by
  # #take_port_reads, each with the S-DSP's clocks (the sound unit's own cycles) and the 65816's master
  # clocks. Its boot program polls the port in a loop of a few cycles, so the word is seen within one
  # sample of its being written.
  def test_the_sound_unit_reading_a_port_is_listed_after_the_write_that_it_saw
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, ASKS_ONCE))
      assert_equal [0, []], core.take_sound_writes, "the first ask starts the log"
      assert_equal [0, []], core.take_port_reads, "the first ask starts the log"

      core.run_frame
      _, writes = core.take_sound_writes
      dropped, reads = core.take_port_reads
      write = writes.find { |entry| entry.to == :port && entry.address.zero? }
      seen = reads.find { |entry| entry.port.zero? && entry.value == 0x77 }

      assert_equal 0, dropped
      assert_equal 0x77, write.value
      refute_nil seen, "the sound unit read the word"
      assert_operator seen.dsp_clocks, :>=, write.dsp_clocks
      assert_operator seen.master_clocks, :>=, write.master_clocks
      assert_operator seen.dsp_clocks - write.dsp_clocks, :<, 32, "within one sample of the write"
      assert_equal reads.map(&:dsp_clocks).sort, reads.map(&:dsp_clocks), "oldest first"
    ensure
      core&.destroy
    end
  end

  # The 65816's arrivals at an address are listed without stopping the run, each with the clocks of the moment
  # the instruction there was about to start, on the axis of the writes: the STA at $8005 of ASKS_ONCE is
  # reached once, before the write it makes, and the BRA after it is reached again and again.
  def test_the_arrivals_at_a_logged_address_are_listed_and_the_run_goes_on
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, ASKS_ONCE))
      core.log_arrivals_at(0x8005, 0x8008)
      assert_equal [0, []], core.take_arrivals, "the first ask starts the log"
      assert_equal [0, []], core.take_sound_writes, "the first ask starts the log"

      core.run_frame
      dropped, arrivals = core.take_arrivals
      _, writes = core.take_sound_writes
      write = writes.find { |entry| entry.to == :port && entry.address.zero? }
      store, branches = arrivals.partition { |arrival| arrival.which.zero? }

      assert_equal 0, dropped
      assert_equal 1, store.size, "the STA is reached once"
      assert_operator branches.size, :>, 1, "the BRA round for ever is reached again and again"
      assert_operator store.first.master_clocks, :<=, write.master_clocks
      # A STA of an absolute address is four cycles, each of six, eight or twelve master clocks (fullsnes, "SNES Timing").
      assert_operator write.master_clocks - store.first.master_clocks, :<=, 4 * 12, "the write comes within the instruction"
      assert_equal arrivals.map(&:master_clocks).sort, arrivals.map(&:master_clocks), "oldest first"
    ensure
      core&.destroy
    end
  end

  def test_no_more_than_sixteen_addresses_can_be_logged
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, ASKS_ONCE))

      assert_raises(ArgumentError) { core.log_arrivals_at(*(1..17)) }
    ensure
      core&.destroy
    end
  end

  # The sound unit's program that starts timer 0 with a divider of 4 (512 of the sound unit's cycles: the timer
  # counts every 128, fullsnes "SNES APU Timers") and polls T0OUT ($FD) for ever, at $0200.
  POLLS_TIMER_0 = [
    0x8F, 0x04, 0xFA, # mov $FA,#4     T0TARGET
    0x8F, 0x01, 0xF1, # mov $F1,#1     CONTROL: timer 0 on
    0xE4, 0xFD,       # L: mov a,$FD   T0OUT, read and cleared
    0xF0, 0xFC,       #    beq L       nothing yet
    0x2F, 0xFA        #    bra L       and again
  ].freeze

  # Native mode, then the sound unit's boot program is handed POLLS_TIMER_0 at $0200 and told to run it (the
  # transfer is the boot program's, fullsnes "SNES APU Bootrom"): wait for $AA on $2140, send the address and a
  # $CC, then each byte with a count the boot program answers, then the address to run with a count two on.
  def uploads_to_the_sound_unit(program)
    code = [0x78, 0x18, 0xFB]                                    # SEI, CLC, XCE
    code += [0xAD, 0x40, 0x21, 0xC9, 0xAA, 0xD0, 0xF9]           # wait: LDA $2140, CMP #$AA, BNE wait
    code += [0xA9, 0x00, 0x8D, 0x42, 0x21, 0xA9, 0x02, 0x8D, 0x43, 0x21] # $2142-3: the address $0200
    code += [0xA9, 0x01, 0x8D, 0x41, 0x21, 0xA9, 0xCC, 0x8D, 0x40, 0x21] # $2141 nonzero, $2140 $CC
    code += [0xAD, 0x40, 0x21, 0xC9, 0xCC, 0xD0, 0xF9]           # wait for $CC back
    program.each_with_index do |byte, count|
      code += [0xA9, byte, 0x8D, 0x41, 0x21, 0xA9, count & 0xFF, 0x8D, 0x40, 0x21] # the byte, then its count
      code += [0xAD, 0x40, 0x21, 0xC9, count & 0xFF, 0xD0, 0xF9]                     # wait for the count back
    end
    code += [0xA9, 0x00, 0x8D, 0x42, 0x21, 0xA9, 0x02, 0x8D, 0x43, 0x21]           # run $0200
    code += [0xA9, 0x00, 0x8D, 0x41, 0x21, 0xA9, (program.size + 2) & 0xFF, 0x8D, 0x40, 0x21]
    code + [0x80, 0xFE]                                                             # BRA -2
  end

  # Each time the sound unit's program finds timer 0 has come round (a read of $FD that returns a count) is
  # listed, oldest first, with the S-DSP's clocks (its own cycles) and the 65816's master clocks. A read that
  # finds nothing is not. With a divider of 4 and the timer counting every 128 cycles, two ticks are 512 cycles
  # apart, give or take the few cycles the program takes to see each.
  def test_the_timer_ticks_the_sound_unit_sees_are_listed_a_period_apart
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, uploads_to_the_sound_unit(POLLS_TIMER_0)))
      assert_equal [0, []], core.take_timer_ticks, "the first ask starts the log"

      10.times { core.run_frame }
      dropped, ticks = core.take_timer_ticks
      gaps = ticks.each_cons(2).map { |before, after| after.dsp_clocks - before.dsp_clocks }

      assert_equal 0, dropped
      assert_operator ticks.size, :>, 100, "a frame is 17000 cycles, so about thirty ticks a frame"
      assert(ticks.all? { |tick| tick.timer.zero? && tick.count.positive? }, "a read that found nothing is no tick")
      assert_equal ticks.map(&:dsp_clocks).sort, ticks.map(&:dsp_clocks), "oldest first"
      assert(gaps.all? { |gap| (gap - 512).abs <= 16 }, "each tick a period after the one before: #{gaps.tally}")
      assert_equal ticks.map(&:master_clocks).sort, ticks.map(&:master_clocks)
    ensure
      core&.destroy
    end
  end

  # POLLS_TIMER_0, with a read of port 0 after each tick: mov a,$F4.
  LOOKS_AFTER_TIMER_0 = [
    0x8F, 0x04, 0xFA, 0x8F, 0x01, 0xF1,
    0xE4, 0xFD, # L: mov a,$FD
    0xF0, 0xFC, #    beq L
    0xE4, 0xF4, #    mov a,$F4   the look
    0x2F, 0xF8  #    bra L
  ].freeze

  # The sound unit's program: a DSP register written, then $20 and $21 stepped, over and over.
  WRITES_REGISTERS_AND_RAM = [
    0x8F, 0x0C, 0xF2, # L: mov $F2,#$0C   the DSP's address: the left main volume
    0x8F, 0x30, 0xF3, #    mov $F3,#$30
    0xAB, 0x20,       #    inc $20
    0xAB, 0x21,       #    inc $21
    0x2F, 0xF4        #    bra L
  ].freeze

  def test_the_writes_to_a_logged_ram_address_are_listed_among_the_dsp_writes
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, uploads_to_the_sound_unit(WRITES_REGISTERS_AND_RAM)))
      core.log_ram_writes_at(0x20)
      core.take_sound_writes
      5.times { core.run_frame }
      dropped, writes = core.take_sound_writes
      unit = writes.reject { |write| write.to == :port }

      assert_equal 0, dropped
      ram = unit.select { |write| write.to == :ram }
      assert_operator ram.size, :>, 100
      assert_equal [0x20], ram.map(&:address).uniq, "the address not named is not listed"
      assert_equal ram.each_index.map { |at| (ram.first.value + at) & 0xFF }, ram.map(&:value)
      after_first = unit.drop_while { |write| write.to != :dsp }
      assert(after_first.each_slice(2).to_a[0..-2].all? { |dsp, mark| dsp.to == :dsp && mark.to == :ram }, "in the program's order")
      assert_equal unit.map(&:dsp_clocks).sort, unit.map(&:dsp_clocks)

      core.log_ram_writes_at
      core.take_sound_writes
      2.times { core.run_frame }
      assert_empty core.take_sound_writes.last.select { |write| write.to == :ram }
    ensure
      core&.destroy
    end
  end

  # Port 0 holds the same byte from the upload's last word on, so the log of port reads lists it
  # once; the look after each tick is listed all the same, with the byte and the tick it followed.
  def test_the_first_read_of_port_0_after_each_tick_is_listed_though_the_byte_is_unchanged
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, uploads_to_the_sound_unit(LOOKS_AFTER_TIMER_0)))
      assert_equal [0, []], core.take_timer_looks, "the first ask starts the log"
      core.take_timer_ticks
      core.take_port_reads

      10.times { core.run_frame }
      _, ticks = core.take_timer_ticks
      _, reads = core.take_port_reads
      dropped, looks = core.take_timer_looks

      assert_equal 0, dropped
      assert_operator looks.size, :>, 100
      assert_equal [LOOKS_AFTER_TIMER_0.size + 2], looks.map(&:value).uniq
      assert_equal ticks.first(looks.size).map(&:dsp_clocks), looks.map(&:tick_dsp_clocks)
      assert_operator reads.count { |read| read.port.zero? }, :<, 20, "the port read log keeps changed bytes alone"
    ensure
      core&.destroy
    end
  end

  def test_a_tick_with_no_read_of_port_0_before_the_next_is_listed_as_not_looked
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, uploads_to_the_sound_unit(POLLS_TIMER_0)))
      core.take_timer_looks

      10.times { core.run_frame }
      _, looks = core.take_timer_looks

      assert_operator looks.size, :>, 100
      assert_equal [nil], looks.map(&:value).uniq
    ensure
      core&.destroy
    end
  end

  # The sound unit's program: at each tick, $20 stepped, and the left main volume told $20's value.
  STEPS_AT_EACH_TICK = [
    0x8F, 0x04, 0xFA, 0x8F, 0x01, 0xF1,
    0xE4, 0xFD,             # L: mov a,$FD
    0xF0, 0xFC,             #    beq L
    0xAB, 0x20,             #    inc $20
    0x8F, 0x0C, 0xF2,       #    mov $F2,#$0C   the left main volume
    0xFA, 0x20, 0xF3,       #    mov $F3,$20
    0x2F, 0xF2              #    bra L
  ].freeze

  # What a state holds is what stood when the program found the tick: what it did after the tick
  # before, so the count and the register are a step behind the tick's own number.
  def test_what_the_sound_unit_held_at_each_tick_is_kept
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, uploads_to_the_sound_unit(STEPS_AT_EACH_TICK)))
      assert_equal [0, []], core.take_timer_states, "the first ask starts the log"
      core.take_timer_ticks

      10.times { core.run_frame }
      _, ticks = core.take_timer_ticks
      dropped, states = core.take_timer_states

      assert_equal 0, dropped
      assert_operator states.size, :>, 100
      assert_equal ticks.map(&:dsp_clocks), states.map(&:dsp_clocks)
      assert_equal (0...states.size).map { |at| at & 0xFF }, states.map { |state| state.direct_page.getbyte(0x20) }
      assert_equal (0...states.size).map { |at| at & 0xFF }, states.map { |state| state.registers.getbyte(0x0C) }
      assert_equal [[128, 256]], states.map { |state| [state.registers.bytesize, state.direct_page.bytesize] }.uniq
    ensure
      core&.destroy
    end
  end

  # A core built from the probe patch before it kept them answers the ask with nothing at all.
  def test_a_core_that_keeps_no_states_says_it_must_be_built_again
    Dir.mktmpdir do |dir|
      core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, RED_BACKDROP))
      def core.memory(id) = id == RubySNESEmulator::Core::TIMER_STATES ? "".b : super
      error = assert_raises(LoadError) { core.take_timer_states }

      assert_match(/built from an older probe patch.*Build it again with `rake compile_core`/m, error.message)
    ensure
      core&.destroy
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, RED_BACKDROP))
    3.times { @core.run_frame }
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  # A run stops where the 65816 is about to start an instruction at a watched address, in the middle of a
  # frame: the frame is not counted, and the next run goes on from there. The cartridge goes round one
  # instruction, so the address it is at after a frame is one it reaches again at once.
  def test_a_run_stops_at_a_watched_address_part_way_through_a_frame
    loop_at = 0x8000 + RED_BACKDROP.size - 2 # the BRA, as the cartridge is loaded at $8000
    frames = @core.frames
    @core.watch_at(0x7F0000, loop_at)

    assert_equal 1, @core.run_to_watch_or_frame_end, "the second address watched is the one reached"
    assert_equal frames, @core.frames, "a run stopped part way through is not a frame"
    assert_includes [loop_at, loop_at + 1], @core.registers[:pc], "at the BRA, its second byte read"

    @core.watch_at
    assert_equal :frame_ended, @core.run_to_watch_or_frame_end
    assert_equal frames + 1, @core.frames
  end

  def test_run_frame_goes_past_a_watched_address_to_the_end_of_the_frame
    frames = @core.frames
    @core.watch_at(0x8000 + RED_BACKDROP.size - 2)
    @core.run_frame

    assert_equal frames + 1, @core.frames
  end

  def test_no_more_than_two_addresses_can_be_watched
    assert_raises(ArgumentError) { @core.watch_at(1, 2, 3) }
  end

  def test_the_picture_is_the_backdrop_colour
    assert_equal [256, 224], [@core.width, @core.height]
    assert_equal [0x001F], @core.colors.uniq
  end

  # The manifest bsnes's heuristics wrote from the header names the board: a LoROM cartridge with
  # no RAM is the plain LOROM board.
  def test_the_manifest_names_the_board_bsnes_took_the_cartridge_for
    assert_match(/^\s*board:\s*LOROM$/, @core.manifest)
    assert_equal "LOROM", @core.board
  end

  # Every one of the fifteen bits reaches the picture: no gamma curve or colour correction stands
  # between the colour memory and what the core hands over.
  def test_a_colour_reaches_the_picture_exactly
    colour = 0x6A65 # red 5, green 19, blue 26
    code = RED_BACKDROP.take(11) + [0xA9, colour & 0xFF, 0x8D, 0x22, 0x21, 0xA9, colour >> 8, 0x8D, 0x22, 0x21,
                                   0xA9, 0x0F, 0x8D, 0x00, 0x21, 0x80, 0xFE]
    core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, code))
    3.times { core.run_frame }
    assert_equal [colour], core.colors.uniq
  ensure
    core&.destroy
  end

  def test_work_ram_reads_what_the_cartridge_stored
    assert_equal 0x1234, @core.wram_read16(0x0100)
  end

  # A state saved puts back the work RAM it was saved with, over whatever was written after.
  def test_a_saved_state_puts_work_ram_back
    @core.wram_write32(0x1000, 0x1234_5678)
    state = @core.serialize
    @core.wram_write32(0x1000, 0x0BAD_F00D)
    @core.unserialize(state)

    assert_equal 0x1234_5678, @core.wram_read32(0x1000)
  end

  def test_colour_memory_reads_what_the_cartridge_wrote
    assert_equal 0x001F, @core.cgram.unpack1("v")
  end

  def test_video_ram_reads_what_the_cartridge_wrote
    assert_equal 0xA5, @core.vram.getbyte(0)
  end

  def test_the_sprite_table_reads_what_the_cartridge_wrote
    assert_equal 544, @core.oam.bytesize
    assert_equal 0x42, @core.oam.getbyte(0)
  end

  # OBSEL ($2101) cannot be read back on the console, so the core hands over what the cartridge
  # wrote: the two sprite sizes in its top three bits, where the sprites' tiles are in the rest.
  def test_obsel_reads_what_the_cartridge_wrote
    code = RED_BACKDROP.take(11) + [0xA9, 0x6B, 0x8D, 0x01, 0x21, 0x80, 0xFE] # LDA #$6B; STA $2101; BRA -2
    core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, code))
    2.times { core.run_frame }

    assert_equal 0x6B, core.obsel
  ensure
    core&.destroy
  end

  def test_the_registers_say_where_the_processor_is
    registers = @core.registers
    assert_includes 0x803B..0x803D, registers.fetch(:pc) & 0xFFFF
    refute registers.fetch(:e), "the cartridge put the processor in native mode"
  end

  def test_two_cores_are_two_consoles
    other = RubySNESEmulator::Core.new(HandMadeCartridge.write(Dir.mktmpdir, RED_BACKDROP.take(3) + [0x80, 0xFE]))
    other.run_frame
    refute_equal 0x1234, other.wram_read16(0x0100)
    assert_equal 0x1234, @core.wram_read16(0x0100)
  ensure
    other&.destroy
  end

  # A console after another has closed is opened from the copy the first one used, and shows
  # nothing of it: its work RAM, its colours and its video RAM are as a console's are out of the box.
  def test_a_console_made_after_another_closed_starts_clean
    @core.destroy
    @core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, RED_BACKDROP.take(3) + [0x80, 0xFE]))
    @core.run_frame

    refute_equal 0x1234, @core.wram_read16(0x0100)
    refute_equal 0x001F, @core.cgram.unpack1("v")
    refute_equal 0xA5, @core.vram.getbyte(0)
  end

  # A console nobody destroyed is collected by Ruby in the end, and its copy of the core is handed
  # out again. The cartridge it held must go with it. bsnes takes a cartridge still in the console
  # out as the next one goes in, and writes that cartridge's RAM to the save file of the next one:
  # the new console would start from a save it was never given.
  def test_a_console_left_without_destroy_hands_its_save_to_nobody
    @core.destroy
    @core = nil
    dropped = Thread.new { drop_console_with_save("\x5A".b * 2048) }.value
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    refute dropped.weakref_alive?, "the dropped console was collected, so its copy is free for the next"

    fresh = Dir.mktmpdir
    @core = RubySNESEmulator::Core.new(HandMadeCartridge.write(fresh, [0x80, 0xFE], **HandMadeCartridge::BATTERY),
                                       save_dir: fresh)
    refute_equal [0x5A], @core.save_ram.bytes.uniq, "the new console started from the dropped console's save"
  end

  # Reads the second port as a program for a Super Multitap does (fullsnes, "SNES Controllers
  # Multiplayer 5"): JOYSER1 ($4017) with the latch held high, then low with WRIO's top bit set,
  # then with it clear, each read's byte stored at $0100, $0101 and $0102.
  MULTITAP_READ = [
    0x78,             # SEI
    0xA9, 0x01,       # LDA #$01
    0x8D, 0x16, 0x40, # STA $4016    latch high
    0xAD, 0x17, 0x40, # LDA $4017    a tap answers 1 on its second line while latched
    0x8D, 0x00, 0x01, # STA $0100
    0x9C, 0x16, 0x40, # STZ $4016    latch low: the buttons are held
    0xAD, 0x17, 0x40, # LDA $4017    B of the controllers on its first two plugs
    0x8D, 0x01, 0x01, # STA $0101
    0xA9, 0x7F,       # LDA #$7F
    0x8D, 0x01, 0x42, # STA $4201    WRIO: the top bit clear picks the other two plugs
    0xAD, 0x17, 0x40, # LDA $4017    B of the controllers on its last two plugs
    0x8D, 0x02, 0x01, # STA $0102
    0x80, 0xFE        # BRA -2
  ].freeze

  # Ports 1 to 4 are the four plugs of a tap in the second port: B held on the second plug and on
  # the third, which a program reads on JOYSER1's second line, then on its first.
  def test_a_multitap_in_the_second_port_hands_over_four_controllers
    core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, MULTITAP_READ))
    core.plug_in_multitap
    core.set_buttons(%i[b], port: 2)
    core.set_buttons(%i[b], port: 3)
    core.run_frame

    assert_equal 0b10, core.wram_read8(0x0100) & 0b11, "the tap is seen"
    assert_equal 0b10, core.wram_read8(0x0101) & 0b11, "the second plug's B, and not the first's"
    assert_equal 0b01, core.wram_read8(0x0102) & 0b01, "the third plug's B"
  ensure
    core&.destroy
  end

  # The voices left out are the listener's, kept beside the console and not in it: a save state
  # leaves them as they are, and the next console switched on, in the same copy of the core or
  # another, hears all eight.
  def test_voices_left_out_are_kept_until_the_next_console_switches_on
    @core.silence_voices([1, 6])
    assert_equal [1, 6], @core.silent_voices
    state = @core.serialize
    @core.silence_voices([])
    @core.unserialize(state)
    assert_empty @core.silent_voices, "a state does not carry them"
    @core.silence_voices([0, 1, 2, 3, 4, 5, 6, 7])
    @core.destroy
    @core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, RED_BACKDROP))

    assert_empty @core.silent_voices
    assert_raises(ArgumentError) { @core.silence_voices([8]) }
  end

  def test_a_plain_controller_in_the_second_port_is_not_a_multitap
    core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, MULTITAP_READ))
    core.set_buttons(%i[b], port: 2)
    core.run_frame

    assert_equal 0, core.wram_read8(0x0100) & 0b10
    assert_equal 0, core.wram_read8(0x0101) & 0b10, "nothing answers on the second line"
  ensure
    core&.destroy
  end

  # Opened on a thread of its own and let go of there: Ruby looks for what is still held on every
  # stack, and a word left on the test's own could keep the console from being collected. Hands
  # back a weak reference, which says whether the console is still alive without keeping it so.
  private def drop_console_with_save(bytes)
    dir = Dir.mktmpdir
    core = RubySNESEmulator::Core.new(HandMadeCartridge.write(dir, [0x80, 0xFE], **HandMadeCartridge::BATTERY),
                                      save_dir: dir)
    core.save_ram = bytes
    core.run_frame
    WeakRef.new(core)
  end
end
