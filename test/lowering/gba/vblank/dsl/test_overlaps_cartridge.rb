# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# a.overlaps?(b) on the Advance's cartridge, read back in the emulator. What every run is held
# to is in test/all/vblank/dsl/test_overlaps.rb.
class TestOverlapsCartridge < Minitest::Test
  include CompiledGame

  A = [10, 10, 8, 8].freeze # spans x 10..18, y 10..18, as in the shared file

  # The same test, run on the console: a green marker is painted only while the two
  # boxes overlap. Two static cases — one overlapping, one apart — prove the verb
  # lowers to hardware, not just the interpreter.
  private def rom_for(a_dims, b_dims)
    compiled_advance_rom("OVERLAP") do
      screen :bitmap
      clear_screen :black
      a = box(*a_dims)
      b = box(*b_dims)
      game_loop do
        fill_rect 100, 80, 4, 4, :green if a.overlaps?(b)
      end
    end
  end

  def test_overlap_lowers_to_hardware
    v = assert_emulator_loads_rom(rom_for(A, [14, 14, 8, 8]), frames: 6)
    assert v.green?(101, 81), "overlapping boxes light the marker on hardware"
  end

  def test_no_overlap_draws_nothing_on_hardware
    v = assert_emulator_loads_rom(rom_for(A, [40, 40, 8, 8]), frames: 6)
    assert v.black?(101, 81), "separated boxes leave the screen clear on hardware"
  end
end
