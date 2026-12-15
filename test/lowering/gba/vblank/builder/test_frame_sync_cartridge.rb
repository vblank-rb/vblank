# frozen_string_literal: true

require "test_helper"

# A wait the game loop's own does not cover, on the Advance's cartridge: it takes its frames there
# as it does on the interpreter (test/all/vblank/builder/test_frame_sync.rb).
class TestFrameSyncCartridge < Minitest::Test
  include EmulatorSupport

  FRAMES = 40

  def test_a_sync_inside_a_repeat_takes_its_frames
    require_emulator!
    rom = VBlank.build("PAUSE", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      n = var :n, 0
      game_loop do
        n += 1
        repeat(3) { wait_vblank }
      end
    end

    v = assert_emulator_loads_rom(rom, frames: FRAMES, vars: rom.var_addresses)
    before = v.var(:n)
    v.step(20)

    assert_equal 5, v.var(:n) - before, "twenty frames are five passes of four frames"
  end
end
