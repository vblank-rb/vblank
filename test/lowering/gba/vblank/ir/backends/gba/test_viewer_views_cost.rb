# frozen_string_literal: true

require "test_helper"
require "viewer_views_cost_games"

# The viewer's views on the Advance, measured in the emulator. No measurement of one of the
# console's own games doing the same job has been taken, so each is held to a budget: it is run a
# few times a frame at most, and each stays under one part in a hundred of a frame's 280,896
# cycles. A look is three arctangents, sines and cosines from a table and the arrows' products; a
# step of a circle needs one of the arctangents, and a frame of a glide one, with the eased share
# and the sums that place the viewer.
class TestViewerViewsCost < Minitest::Test
  FRAME_CYCLES = 280_896

  # Measured: a look 1,800 cycles, a step of a circle 1,400, a frame of a glide 1,400, a reading
  # of the heading 320, of the upright facing 40 level and 610 turned while tipped.
  BOUNDS = { look: 2_400, orbit: 1_800, glide_step: 2_000, heading: 420,
             upright: 150, upright_tipped: 800 }.freeze

  BOUNDS.each do |operation, bound|
    define_method(:"test_a_#{operation}_costs_under_#{bound}_cycles") do
      cost = ViewerViewsCostGames.cycles_each(:gba, operation, FRAME_CYCLES)

      assert_operator cost, :<, bound, "a #{operation} costs #{cost.round} cycles"
    end
  end
end
