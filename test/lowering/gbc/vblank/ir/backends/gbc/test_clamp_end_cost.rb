# frozen_string_literal: true

require "test_helper"
require "clamp_end_cost_games"

# A number held to one end costs one compare on the Color's cartridge (ClampEndCostGames), and the
# routine that holds one at a floor alone is carried only by a game that does.
class TestClampEndCostOnColor < Minitest::Test
  include ClampEndCostGames

  # rt_clamp32_floor as SM83: push hl, call rt_cmp32, pop hl, cp 1, ret nz, jp rt_read_int32.
  # rt_clamp32 compares to 1 and then jumps relative, and to 2 before its ret nz, so only the
  # floor's routine holds this run.
  FLOOR_ROUTINE = /\xE5\xCD..\xE1\xFE\x01\xC0\xC3/n

  def test_one_end_is_one_compare
    assert_one_end_is_one_compare(:gbc)
  end

  def test_the_floor_routine_is_carried_only_by_a_game_that_clamps_to_a_floor
    assert_match FLOOR_ROUTINE, cartridge_bytes { |x| x.clamp(-7, HIGHEST) }
    refute_match FLOOR_ROUTINE, cartridge_bytes { |x| x.clamp(LOWEST, 5) }
    refute_match FLOOR_ROUTINE, cartridge_bytes { |x| x.clamp(-7, 5) }
  end

  private def cartridge_bytes(&held)
    rom = VBlank.build("CLAMPS", console: :gbc, out: StringIO.new, err: StringIO.new) do
      x = var :x, 0
      m = var :m, 0
      game_loop do
        x += 3
        m = held.call(x)
        wait_vblank
      end
    end
    (rom.respond_to?(:bytes) ? rom.bytes : rom.buffer).b
  end
end
