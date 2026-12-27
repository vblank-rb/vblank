# frozen_string_literal: true

require "test_helper"
require "scene_write_games"

# What it costs the Super Nintendo to keep a block of cells off the screen while its scene is down.
# The test of which scene is up goes round the block, so it is paid once and not for each cell.
class TestSNESDownSceneCellCost < Minitest::Test
  include SceneWriteCostGames

  # A frame's master clocks: 262 lines of 1364 (fullsnes, "SNES Timings"). One test of the scene is
  # a load, a compare and a branch, more than the budget for a cell.
  CLOCKS_A_FRAME = 262.0 * 1364
  MOST_CLOCKS_A_CELL_OF_A_BLOCK_ADDS = 8

  def test_a_block_of_cells_is_tested_once
    clocks = share_a_guarded_cell_adds(:snes, :block) * CLOCKS_A_FRAME

    assert_operator clocks, :<=, MOST_CLOCKS_A_CELL_OF_A_BLOCK_ADDS, "the test added #{clocks.round(1)} clocks a cell"
  end
end
