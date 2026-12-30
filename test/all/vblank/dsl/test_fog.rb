# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# `fog from:, to:, color:`: things far ahead of the viewer fade into a color. Every run asserts
# what every console draws the same: a face wholly nearer than `from:` shows its own color, one
# wholly past `to:` shows the fog's, and `fog: false` draws a face with no fog. How much fog a
# face between the two takes is each console's own to round (test/interpreter/vblank/ir/backends/
# test_reference_fog.rb, and test/console/<console>/).
class TestFog < Minitest::Test
  include CompiledGame

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  # The colors at the middle of the view and a quarter of its width to either side, where a game
  # draws its cards: a card half as far to a side as it is ahead lands there from any distance,
  # and a card a fifth as wide as it is far takes the same part of the view.
  private def colors_of_cards(&cards)
    program = compiled_game("FOG") do
      screen :bitmap, tear_free: true
      fog from: 6.0, to: 18.0, color: :blue
      { near_card: 2.0, far_card: 30.0 }.each do |name, ahead|
        half = ahead * 0.1
        place name do
          face point(-half, half, 0.0), point(half, half, 0.0), point(half, -half, 0.0), point(-half, -half, 0.0),
               color: :red
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        instance_exec(eye, &cards)
      end
    end
    screen = game_player.run(program, frames: 3).screen
    [-1, 0, 1].map { |side| screen.pixel((screen.width / 2) + (side * screen.width / 4), screen.height / 2) }
  end

  def test_a_face_nearer_than_from_keeps_its_color_and_one_past_to_is_the_color_of_the_fog
    cards = colors_of_cards do |eye|
      draw_place :near_card, seen_by: eye, at: [-1.0, 0.0, 2.0]
      draw_place :far_card, seen_by: eye, at: [15.0, 0.0, 30.0]
    end

    assert_equal [RED, 0, BLUE], cards
  end

  # A floor running into the fog, a turned box part way in, and two cards reaching into each other,
  # one drawn with no fog: the run's check holds every pixel of them, the cards sorted face by face.
  # The floor is three faces, so that the pixels asserted are on a face wholly before the fog and
  # on one wholly past it, which every console draws alike.
  def test_shapes_part_way_into_the_fog_fade_the_same_way_on_every_pass
    program = compiled_game("DEEPER") do
      screen :bitmap, tear_free: true
      fog from: 8.0, to: 16.0, color: :blue
      place :floor do
        [[60.0, 16.0], [16.0, 8.0], [8.0, 1.0]].each do |far, near|
          face point(-6.0, 0.0, far), point(6.0, 0.0, far), point(6.0, 0.0, near), point(-6.0, 0.0, near), color: :red
        end
      end
      place :crate do
        box size: 1.5, color: :white
      end
      place :card do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :green
      end
      eye = viewer :eye, at: [0.0, 2.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      once_a_frame do
        spin.turn :left, by: 7
      end
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye
        draw_place :crate, seen_by: eye, at: [-2.5, 1.0, 9.0], facing: spin.facing
        draw_place :card, seen_by: eye, at: [2.0, 1.0, 7.0], facing: spin.facing
        draw_place :card, seen_by: eye, at: [2.4, 1.2, 7.0], fog: false
      end
    end
    screen = game_player.run(program, frames: 6).screen
    middle = screen.width / 2

    assert_equal [RED, BLUE], [screen.pixel(middle, screen.height - 2), screen.pixel(middle, screen.height * 9 / 16)]
  end

  def test_a_fog_setting_that_is_not_true_or_false_is_refused
    [nil, :none].each do |setting|
      error = assert_raises(ArgumentError) do
        colors_of_cards { |eye| draw_place :far_card, seen_by: eye, fog: setting }
      end

      assert_match(/fog: true/, error.message)
    end
  end

  def test_a_place_drawn_with_fog_false_keeps_its_color_however_far
    cards = colors_of_cards do |eye|
      draw_place :far_card, seen_by: eye, at: [-15.0, 0.0, 30.0], fog: false
      draw_place :far_card, seen_by: eye, at: [15.0, 0.0, 30.0]
    end

    assert_equal [RED, 0, BLUE], cards
  end
end
