# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What the Color's processor held as it reached a place in the program (Core#take_arrivals). The
# cartridge puts a different number in every register, so one read as another, or not read, shows.
class TestColorArrivals < Minitest::Test
  START = 0x150
  PLACE = START + 19

  def test_an_arrival_has_every_register
    Dir.mktmpdir do |dir|
      path = File.join(dir, "registers.gb")
      File.binwrite(path, cartridge.pack("C*"))
      core = RubyGBAEmulator::Core.new(path)
      core.record_arrivals([PLACE])
      5.times { core.run_frame }
      pc, af, bc, de, hl, sp = core.take_arrivals.fetch(0)
      assert_equal [PLACE, 0x1250, 0x2345, 0x4567, 0x6789, 0xDFF0], [pc, af, bc, de, hl, sp]
    ensure
      core&.destroy
    end
  end

  private

  def cartridge
    rom = Array.new(0x8000, 0)
    rom[0x100, 4] = [0x00, 0xC3, START & 0xFF, START >> 8] # nop, then jp to the start
    rom[0x104, 48] = VBlank::Console::GBCHardware::LOGO
    rom[0x143] = 0x80 # runs on the Color too
    rom[START, 21] = [
      0x31, 0xF0, 0xDF, # ld sp, 0xDFF0
      0x01, 0x50, 0x12, # ld bc, 0x1250
      0xC5,             # push bc
      0xF1,             # pop af: A = 0x12 and the flags 0x50
      0x01, 0x45, 0x23, # ld bc, 0x2345
      0x11, 0x67, 0x45, # ld de, 0x4567
      0x21, 0x89, 0x67, # ld hl, 0x6789
      0x00, 0x00,       # nop
      0x18, 0xFE        # PLACE: jr to itself
    ]
    rom[0x14D] = (0x134..0x14C).reduce(0) { |sum, at| (sum - rom[at] - 1) & 0xFF }
    rom
  end
end
