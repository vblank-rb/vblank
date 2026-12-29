# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The shapes a place's block names, drawn on every run that plays games as the PlayStation: the
# Advance's games (test/console/gba/vblank/dsl/test_shapes_on_the_advance.rb), laid out for the
# Advance's screen, which lands at the top left of the PlayStation's bigger one. A shape's colors
# are made for the console a game is built for, so what is the PlayStation's own is asked of a
# game built for it.
class TestShapesOnThePlayStation < Minitest::Test
  include ShapeGames::ShapeTests

  # The PlayStation shows 32 levels of red, so a lit side's color is darkened in 32 steps: the
  # near side of a box keeps 27 of them and its left side 25.
  def test_a_lit_side_is_darkened_in_as_many_steps_as_the_screen_shows
    near = seen_on_the_playstation(at: [0.0, 0.0, -5.0]) { box size: 2.0, color: :red }
    left = seen_on_the_playstation(at: [-5.0, 0.0, 0.0], turn: [:right, 90]) { box size: 2.0, color: :red }

    assert_equal [26, 24], [near, left].map { |screen| middle(screen) & 0x1F }
  end

  def test_a_ball_takes_a_shade_for_each_way_it_faces
    screen = seen_on_the_playstation(at: [0.0, 0.0, -5.0]) { ball radius: 1.5, sides: 32, color: :white }
    colors = (60...260).step(2).flat_map { |x| (40...200).step(2).map { |y| screen.pixel(x, y) } }.uniq

    assert_operator colors.length, :>, 8, "black and more than seven shades: #{colors}"
  end

  private def seen_on_the_playstation(at:, turn: nil, &shapes)
    game = VBlank.game("STEPS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:thing, &shapes)
      eye = viewer :eye, at: at
      eye.turn(*turn.take(1), by: turn.last) if turn
      game_loop do
        clear_screen :black
        draw_place :thing, seen_by: eye
      end
    end
    game_player.run(game.program(console: :ps1), frames: 2).screen
  end

  private def middle(screen) = screen.pixel(160, 120)
end
