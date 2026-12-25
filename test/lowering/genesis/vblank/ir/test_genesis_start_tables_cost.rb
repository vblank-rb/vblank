# frozen_string_literal: true

require "test_helper"
require "start_table_cost_games"

# What the numbers an Array starts with cost to copy in on the Genesis (IR::StartTables).
class TestGenesisStartTablesCost < Minitest::Test
  FRAME_CYCLES = 262 * 488

  # The Array's slots are four bytes and its table's entries one, so a number is `move.b (a0)+,d0`
  # (8 cycles), `move.l d0,(a1)+` (12) and `dbra` (10) (M68000 User's Manual, "Instruction
  # Execution Times").
  BUDGET_A_NUMBER = 32

  def test_a_number_an_array_starts_with_costs_a_move_and_a_count
    cost, passes = StartTableCostGames.cycles_a_number(:genesis, FRAME_CYCLES, under: 120)

    assert_operator passes, :>, 59
    assert_operator cost, :<=, BUDGET_A_NUMBER
  end
end
