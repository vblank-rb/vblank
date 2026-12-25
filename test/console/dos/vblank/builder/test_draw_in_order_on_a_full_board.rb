# frozen_string_literal: true

require "test_helper"
require "draw_order_board_tests"

# The same order on a whole game of checkers' pieces, twenty-four of them, which DOS draws with
# none left out: a console that leaves pieces of sprites out of a crowded line or a full sprite
# table cannot show them all.
class TestDrawInOrderOnAFullBoard < Minitest::Test
  include DrawOrderBoardTests

  private def spots = FULL_BOARD
end
