# frozen_string_literal: true

require "test_helper"
require "start_table_cost_games"

# What the numbers an Array starts with cost to copy in on the Color (IR::StartTables).
class TestStartTablesCostOnTheColor < Minitest::Test
  # A frame at double speed, in clock cycles (Pan Docs, "CGB Registers", KEY1).
  FRAME_CLOCKS = 140_448

  # A byte read from the cartridge and written to work memory is `ld a,(hl+)`, `ld (de),a`,
  # `inc de` and the count: 10 machine cycles of 4 clocks each (Pan Docs, "CPU instruction set").
  BUDGET_A_NUMBER = 12 * 4

  def test_a_number_an_array_starts_with_costs_a_block_copy
    cost, passes = StartTableCostGames.cycles_a_number(:gbc, FRAME_CLOCKS, under: 120)

    assert_operator passes, :>, 59
    assert_operator cost, :<=, BUDGET_A_NUMBER
  end
end
