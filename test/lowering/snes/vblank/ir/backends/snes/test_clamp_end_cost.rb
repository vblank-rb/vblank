# frozen_string_literal: true

require "test_helper"
require "clamp_end_cost_games"

# A number held to one end costs one compare on the SuperNintendo's cartridge (ClampEndCostGames).
class TestClampEndCostOnSuperNintendo < Minitest::Test
  include ClampEndCostGames

  def test_one_end_is_one_compare
    assert_one_end_is_one_compare(:snes)
  end
end
