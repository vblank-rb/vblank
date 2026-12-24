# frozen_string_literal: true

require "test_helper"
require "whole_part_cost_games"

# A fraction's whole part on the Genesis, measured in the emulator. The number is a long of 16 bits
# of whole above 16 of fraction, so the 68000 takes the whole part with SWAP and EXT.L, 8 cycles,
# where an ASR.L by a count of 16 in a register is 40 (68000 timing tables, "Shift/Rotate
# Instruction Execution Times"). `to_i` rounds toward zero, which differs from `floor` only below
# zero, so on a number above zero it is a TST.L and one short branch more.
class TestGenesisWholePartCost < Minitest::Test
  # A frame's 68000 cycles: 262 lines of 488.
  FRAME_CYCLES = 262 * 488

  def test_floor_costs_little_more_than_a_whole_number
    extra = cycles(:floor) - cycles(:whole)

    assert_operator extra, :<, 40, "floor costs #{extra.round} cycles more than a whole number read"
  end

  def test_to_i_of_a_number_above_zero_costs_little_more_than_floor
    extra = cycles(:to_i) - cycles(:floor)

    assert_operator extra, :<, 30, "to_i costs #{extra.round} cycles more than floor"
  end

  private def cycles(take) = WholePartCostGames.cycles_a_turn(:genesis, take, FRAME_CYCLES)
end
