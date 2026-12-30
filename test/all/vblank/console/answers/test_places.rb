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

  # Black glass over half of a green wall leaves the wall there at half strength.
  def test_a_see_through_face_of_a_drawn_place_mixes_with_what_is_behind_it
    solid = proc do
      screen :bitmap, tear_free: true
      place :panes do
        face point(-3.0, 3.0, 0.0), point(3.0, 3.0, 0.0), point(3.0, -3.0, 0.0), point(-3.0, -3.0, 0.0),
             color: rgb(0, 24, 0)
        face point(-2.0, 2.0, 0.0), point(2.0, 2.0, 0.0), point(2.0, -2.0, 0.0), point(-2.0, -2.0, 0.0), color: :black
      end
      eye = viewer :eye, at: [0.0, 0.0, -3.5]
      drawing = 0
      game_loop do
        draw_place :panes, seen_by: eye if drawing == 1
        drawing = 1
      end
    end
    half = VBlank::Graphics::Color.rgb(0, 12, 0)
    assert_answer :draw_place, limit: :see_through_faces, shows: { [100, 80] => half }, without: solid do
      screen :bitmap, tear_free: true
      place :panes do
        face point(-3.0, 3.0, 0.0), point(3.0, 3.0, 0.0), point(3.0, -3.0, 0.0), point(-3.0, -3.0, 0.0),
             color: rgb(0, 24, 0)
        face point(-2.0, 2.0, 0.0), point(2.0, 2.0, 0.0), point(2.0, -2.0, 0.0), point(-2.0, -2.0, 0.0),
             color: :black, transparency: 50
      end
      eye = viewer :eye, at: [0.0, 0.0, -3.5]
      drawing = 0
      game_loop do
        draw_place :panes, seen_by: eye if drawing == 1
        drawing = 1
      end
    end
  end

  # A wall with a picture on it, past where the fog is full, shows the fog's color. Its line with
  # `fog: false` shows the picture.
  def test_fog_takes_a_far_face_that_shows_a_picture
    clear = proc do
      screen :bitmap, tear_free: true
      fog from: 1.0, to: 2.0, color: :green
      image :checks, width: 2, height: 2, data: %i[white red red white]
      place :wall do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :checks, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, -2.5]
      drawing = 0
      game_loop do
        draw_place :wall, seen_by: eye, fog: false if drawing == 1
        drawing = 1
      end
    end
    assert_answer :fog, limit: :fog_over_pictures, needs: :draw_place, shows: { [100, 80] => :green }, without: clear,
                  stops: { ps1: "is drawn into fog" } do
      screen :bitmap, tear_free: true
      fog from: 1.0, to: 2.0, color: :green
      image :checks, width: 2, height: 2, data: %i[white red red white]
      place :wall do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :checks, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, -2.5]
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
