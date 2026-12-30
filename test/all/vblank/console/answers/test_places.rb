# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The cases of the places verbs a console answers (AnswerCases says what a case is held to).
class TestPlaceAnswers < Minitest::Test
  include AnswerCases

  # A yellow light from the viewer's side on a box that covers (100, 80) on every console's
  # screen: its near side is yellow there. The box is drawn from the second pass on: every frame
  # is compared from the first, and in that one the Advance shows no finished pass yet.
  def test_a_light_colors_the_shapes_of_a_drawn_place
    assert_answer :sunlight, needs: :draw_place, shows: { [100, 80] => :yellow }, without: unlit_wall do
      screen :bitmap, tear_free: true
      sunlight from: [0, 0, -1], color: :yellow
      place(:wall) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [0.0, 0.0, -3.5]
      drawing = 0
      game_loop do
        draw_place :wall, seen_by: eye if drawing == 1
        drawing = 1
      end
    end
  end

  # The box is farther than where the fog is full, so it shows the fog's color.
  def test_fog_takes_the_far_shapes_of_a_drawn_place
    assert_answer :fog, needs: :draw_place, shows: { [100, 80] => :green }, without: unlit_wall do
      screen :bitmap, tear_free: true
      fog from: 1.0, to: 2.0, color: :green
      place(:wall) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [0.0, 0.0, -3.5]
      drawing = 0
      game_loop do
        draw_place :wall, seen_by: eye if drawing == 1
        drawing = 1
      end
    end
  end

  # The same box under the light a game has without `sunlight`.
  private def unlit_wall
    proc do
      screen :bitmap, tear_free: true
      place(:wall) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [0.0, 0.0, -3.5]
      drawing = 0
      game_loop do
        draw_place :wall, seen_by: eye if drawing == 1
        drawing = 1
      end
    end
  end
end
