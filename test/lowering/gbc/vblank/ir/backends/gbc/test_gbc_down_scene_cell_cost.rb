# frozen_string_literal: true

require "test_helper"
require "scene_write_games"

# What it costs the Color to keep a cell off the screen while its scene is down. A scene's number
# is from nought and "no scene" is -1, so its low byte alone says which scene is up: a cell that
# can be changed from outside its scene pays LD A,[nn], CP A,n and JP NZ, nine machine cycles
# (Pan Docs, "CPU Instruction Set"), where a compare of all four bytes is nearly thirty. A block of
# cells pays that once.
class TestGBCDownSceneCellCost < Minitest::Test
  include SceneWriteCostGames

  # A frame's machine cycles at double speed: 154 lines of 228.
  CYCLES_A_FRAME = 154.0 * 228

  MOST_CYCLES_A_CELL_ADDS = 10
  MOST_CYCLES_A_CELL_OF_A_BLOCK_ADDS = 1

  def test_a_cell_that_can_change_from_outside_its_scene_compares_one_byte
    cycles = share_a_guarded_cell_adds(:gbc, :lines) * CYCLES_A_FRAME

    assert_operator cycles, :<=, MOST_CYCLES_A_CELL_ADDS, "the test added #{cycles.round(1)} cycles a cell"
  end

  def test_a_block_of_cells_is_tested_once
    cycles = share_a_guarded_cell_adds(:gbc, :block) * CYCLES_A_FRAME

    assert_operator cycles, :<=, MOST_CYCLES_A_CELL_OF_A_BLOCK_ADDS, "the test added #{cycles.round(1)} cycles a cell"
  end
end
