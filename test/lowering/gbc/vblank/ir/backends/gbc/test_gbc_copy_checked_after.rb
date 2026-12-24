# frozen_string_literal: true

require "test_helper"

# A copy of tiles made as a pass ends is looked at once it is done, not before: the display's mode
# says whether video memory was still open (Runtime::TileCopies, rt_tiles_sent). The display
# shuts it only while it draws from it, mode 3 (Pan Docs, "Accessing VRAM and OAM"), so the blank,
# mode 1, and line 0's OAM scan, mode 2, which comes before the first mode 3, are both still in
# time. This cartridge copies one tile at a chosen dot after the blank begins and records what the
# look after it made of it.
class TestGBCCopyCheckedAfter < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  H = VBlank::Console::GBCHardware

  DELAY_AT = 0xC100 # how many instructions of 2 dots, low byte first, stand before the check
  RESULT_AT = 0xC102
  IN = 1
  MISSED = 2

  MOST_DELAY = 512
  # The mode is read this long after the copy's routine is called, at double speed: a tile's 32
  # dots, and the instructions from the call to the end of the read.
  STARTED_DOTS = 32 + (2 * 19)

  # The dots from the start of the blank, at which the mode is read. A window keeps clear of the
  # edges by a few dots, since the blank is timed by the interrupt that opens it.
  OPEN = { "the blank's last line" => (4380...4530), "line 0's OAM scan" => (4575...4615) }.freeze
  SHUT = { "line 0 drawn" => (4670...4790), "line 0 after it" => (4850...4990),
           "line 1's OAM scan" => (5030...5080) }.freeze

  def test_a_copy_that_ends_before_the_first_line_is_drawn_is_in_and_one_that_ends_later_is_not
    reads = swept
    (OPEN.to_a.map { |name, dots| [name, dots, IN] } + SHUT.to_a.map { |name, dots| [name, dots, MISSED] })
      .each do |name, dots, expected|
        in_window = reads.select { |dot, _| dots.cover?(dot) }

        assert_operator in_window.size, :>=, 4, name
        assert_equal [expected], in_window.map(&:last).uniq, name
      end
  end

  private

  # The dot of each read of the mode, and what the check made of it, over delays that step across
  # the end of the blank and the lines after.
  def swept
    VBlank::Diagnostics::Emulator.load!
    linked = harness
    check = linked.address_of("check")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "check.gbc")
      File.binwrite(path, VBlank::Cartridge::GBCROM.new(linked.banks, title: "CHECKED").bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals([H::VBLANK_VECTOR, check])
      reads = (0...MOST_DELAY).step(3).filter_map { |delay| read_at(core, delay, check) }
      core.destroy
      reads
    end
  end

  def read_at(core, delay, check)
    core.bus_write32(DELAY_AT, delay) # and nought at RESULT_AT
    seen = Array.new(3) do
      core.run_frame
      core.take_arrivals
    end.flatten(1)
    at = seen.rindex { |pc, *| pc == check }
    blank = at && seen.first(at).reverse.find { |pc, *| pc == H::VBLANK_VECTOR }
    return unless blank

    [((seen[at].last - blank.last) / 2) + STARTED_DOTS, core.bus_read8(RESULT_AT)]
  end

  # A cartridge that waits for each blank, waits out the delay written at DELAY_AT and checks.
  def harness
    asm = GBC::SM83.new("harness", home: :fixed)
    GBC::Runtime::Boot.emit(asm, main: "main")
    GBC::Runtime::Boot.emit_display_off(asm)
    GBC::Runtime::Boot.emit_clear(asm)
    asm.label("rt_start")
    asm.ret
    asm.label("rt_vblank_interrupt")
    asm.label("rt_hblank_interrupt")
    asm.reti
    asm.label("rt_halt")
    asm.halt
    asm.jump_relative("rt_halt")
    emit_main(asm)
    GBC::Linker.new([*GBC::Runtime::Boot.vector_sections, asm.section], fixed_from: H::HEADER_END).link
  end

  def emit_main(asm)
    asm.label("main")
    asm.load(:a, H::LCDC_ON | 0x11)
    asm.load_high(H::LCDC, :a)
    asm.load(:a, H::INT_VBLANK)
    asm.load_high(H::IE, :a)
    asm.label("frame")
    asm.xor_a(:a)
    asm.load_high(H::IF, :a)
    asm.ei
    asm.halt
    asm.di
    asm.load(:bc, 300) # most of the blank, 7 instructions a turn
    asm.label("wait")
    asm.dec(:bc)
    asm.load(:a, :b)
    asm.or_a(:c)
    asm.jump_relative(:nz, "wait")
    emit_jump_into_nops(asm)
    emit_check(asm)
    memory = GBC::Memory.new
    GBC::Runtime::TileCopies.reserve(memory, runs: false, loads: true)
    GBC::Runtime::TileCopies.emit_copy(asm, memory)
  end

  # HL = the address DELAY_AT bytes before the check, and the nops from there to it are run.
  def emit_jump_into_nops(asm)
    asm.load(:hl, "check")
    asm.load(:a, [DELAY_AT])
    asm.load(:c, :a)
    asm.load(:a, [DELAY_AT + 1])
    asm.load(:b, :a)
    asm.load(:a, :l)
    asm.sub_a(:c)
    asm.load(:l, :a)
    asm.load(:a, :h)
    asm.sbc_a(:b)
    asm.load(:h, :a)
    asm.jump(:hl)
    MOST_DELAY.times { asm.nop }
  end

  def emit_check(asm)
    asm.label("check")
    asm.xor_a(:a) # one tile
    asm.call("rt_tiles_sent")
    asm.di
    asm.jump_relative(:nz, "missed")
    asm.load(:a, IN)
    asm.load([RESULT_AT], :a)
    asm.jump_relative("done")
    asm.label("missed")
    asm.load(:a, MISSED)
    asm.load([RESULT_AT], :a)
    asm.label("done")
    asm.jump("frame")
  end
end
