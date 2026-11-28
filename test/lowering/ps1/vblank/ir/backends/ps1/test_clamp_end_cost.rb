# frozen_string_literal: true

require "test_helper"
require "clamp_end_cost_games"

# A number held to one end costs one compare on the PlayStation's cartridge (ClampEndCostGames).
class TestClampEndCostOnPlayStation < Minitest::Test
  include ClampEndCostGames

  def test_one_end_is_one_compare
    assert_one_end_is_one_compare(:ps1)
  end
end
