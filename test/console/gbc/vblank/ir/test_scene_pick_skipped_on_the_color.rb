# frozen_string_literal: true

require "test_helper"
require "all/vblank/ir/test_scene_picked_inside_a_test"

# A console that places a pass's sprites before it waits for the screen keeps the number each pick
# read (IR::Frames.loop_in_console_order), so a pass that skips the pick goes on showing the scene
# picked last, its floor and its sprite.
class TestScenePickSkippedOnTheColor < Minitest::Test
  include TwoLevelsGame

  def test_a_pass_that_skips_the_pick_shows_the_scene_picked_last
    red_and_white = [Graphics::Color.resolve(:red), Graphics::Color.resolve(:white)]

    assert_equal [red_and_white] * FRAMES.size, seen(:skipped_from_the_change)
  end
end
