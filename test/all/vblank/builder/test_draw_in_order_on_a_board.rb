# frozen_string_literal: true

require "test_helper"
require "draw_order_board_tests"

# A draw order over a board of tiles with a few pieces and sprites in no order, on every run.
class TestDrawInOrderOnABoard < Minitest::Test
  include DrawOrderBoardTests

  private def spots = SMALL_BOARD
end
