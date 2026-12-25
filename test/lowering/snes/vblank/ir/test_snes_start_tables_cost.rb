# frozen_string_literal: true

require "test_helper"
require "start_table_cost_games"

# What the numbers an Array starts with cost to copy in on the Super Nintendo (IR::StartTables).
class TestSNESStartTablesCost < Minitest::Test
  # The console's own block move, MVN, takes seven processor cycles a byte (fullsnes, "65XX Block
  # Move"). A cycle is 6 master clocks, or 8 where it reads the cartridge or writes work memory
  # ("SNES Timing"), so a number of two bytes is at most 112.
  BLOCK_MOVE_BUDGET = 112

  # A number kept in a byte is widened to the Array's two as it is copied: `lda long,x`, `and`,
  # `sta [dp],y`, two `iny`, `inx`, `cpx` and `bne`, 28 processor cycles (fullsnes, "65XX Opcodes").
  WIDENING_BUDGET = 28 * 8

  def test_numbers_as_wide_as_the_array_are_copied_by_block_move
    assert_copy_costs_at_most(BLOCK_MOVE_BUDGET, under: 1000)
  end

  def test_numbers_narrower_than_the_array_are_widened_in_one_loop
    assert_copy_costs_at_most(WIDENING_BUDGET, under: 120)
  end

  private def assert_copy_costs_at_most(budget, under:)
    cost, passes = StartTableCostGames.cycles_a_number(:snes, VBlank::Console.described(:snes).cycles_a_frame, under: under)

    assert_operator passes, :>, 59
    assert_operator cost, :<=, budget
  end
end
