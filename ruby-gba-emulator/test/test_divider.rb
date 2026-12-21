# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Core#divider: the Game Boy's divider count, which the sound chip's frame sequencer is stepped
# from. The count read before any frame runs says where it stands at every later clock, a count
# for each 16 clocks of the processor (the clock counts the processor's clocks in double), and
# DIV, the register a game can read, is that count's top byte (Pan Docs, "Timer and Divider
# Registers").
class TestDivider < Minitest::Test
  include RubyGBAEmulatorTestSupport

  UNITS_A_COUNT = 32
  DIV = 0xFF04

  private def spinning_cartridge
    rom = Array.new(0x8000, 0)
    rom[0x100, 4] = [0x00, 0xC3, 0x50, 0x01] # nop; jp 0x0150
    rom[0x104, 48] = VBlank::Console::GBCHardware::LOGO
    rom[0x143] = 0x80
    rom[0x150, 2] = [0x18, 0xFE] # jr -2
    rom[0x14D] = (0x134..0x14C).reduce(0) { |sum, at| (sum - rom[at] - 1) & 0xFF }
    rom.pack("C*")
  end

  private def with_core
    Dir.mktmpdir do |dir|
      path = File.join(dir, "div.gb")
      File.binwrite(path, spinning_cartridge)
      core = RubyGBAEmulator::Core.new(path)
      yield core
    ensure
      core&.destroy
    end
  end

  def test_the_count_before_any_frame_says_what_div_reads_at_every_later_clock
    with_core do |core|
      count, clock, step, = core.divider
      assert_includes 0..7, step
      5.times do
        core.run_frame
        expected = ((count + ((core.global_time - clock) / UNITS_A_COUNT)) >> 4) & 0xFF
        assert_equal expected, core.bus_read8(DIV), "DIV at clock #{core.global_time}"
      end
    end
  end
end
