# frozen_string_literal: true

require "test_helper"
require "whole_part_cost_games"

# A fraction's whole part on the Super Nintendo, measured in bsnes. The number is 16 bits of
# whole above 16 of fraction, so its `floor` is the top half moved down and given its sign, a few
# loads and stores of the direct page. Its `to_i` rounds toward zero, which differs from `floor`
# only below zero, so on a number above zero it is the same moves and one branch: BPL on the top
# half (WDC W65C816S data sheet, instruction cycle counts).
class TestSNESWholePartCost < Minitest::Test
  CLOCKS_A_FRAME = VBlank::Console.described(:snes).cycles_a_frame

  def test_to_i_of_a_number_above_zero_costs_little_more_than_floor
    extra = clocks(:to_i) - clocks(:floor)

    assert_operator extra, :<, 120, "to_i costs #{extra.round} master clocks more than floor"
  end

  private def clocks(take) = WholePartCostGames.cycles_a_turn(:snes, take, CLOCKS_A_FRAME)
end
