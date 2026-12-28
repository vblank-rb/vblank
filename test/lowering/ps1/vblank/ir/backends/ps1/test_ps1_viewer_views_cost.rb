# frozen_string_literal: true

require "test_helper"
require "viewer_views_cost_games"

# The viewer's views on the PlayStation, measured in the emulator. No measurement of one of the
# console's own games doing the same job has been taken, so each is held to a budget: it is run a
# few times a frame at most, and each stays under one part in a hundred of a frame's 566,122
# cycles. The sums are the Advance's test's.
class TestPS1ViewerViewsCost < Minitest::Test
  # A frame's cycles: 33.8688 MHz over 59.83 frames a second.
  FRAME_CYCLES = 566_122

  # Measured: a look 2,100 cycles, a step of a circle 2,100, a frame of a glide 3,800, a reading
  # of the heading 320, of the upright facing 65 level and 800 turned while tipped.
  BOUNDS = { look: 2_800, orbit: 2_500, glide_step: 4_600, heading: 420,
             upright: 150, upright_tipped: 1_050 }.freeze

  BOUNDS.each do |operation, bound|
    define_method(:"test_a_#{operation}_costs_under_#{bound}_cycles") do
      cost = ViewerViewsCostGames.cycles_each(:ps1, operation, FRAME_CYCLES)

      assert_operator cost, :<, bound, "a #{operation} costs #{cost.round} cycles"
    end
  end
end
