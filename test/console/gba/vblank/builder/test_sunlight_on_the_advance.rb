# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The light on a place's shapes (`sunlight`), on every run that plays games as the Advance.
class TestSunlightOnTheAdvance < Minitest::Test
  include ShapeGames::SunlightTests

  # A light with a color of its own still darkens a color in eight steps.
  def test_a_ball_under_a_colored_light_takes_few_colors
    drawn = lit_picture do
      screen :bitmap, tear_free: true
      sunlight from: [0, 1, 0], color: :yellow, everywhere: rgb(4, 4, 12)
      place(:thing) { ball radius: 1.5, sides: 32, color: :white }
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      game_loop { draw_place :thing, seen_by: eye }
    end
    colors = (40...200).step(2).flat_map { |x| (20...140).step(2).map { |y| drawn.pixel(x, y) } }.uniq

    assert_includes 4..8, colors.length, "black and at most seven shades: #{colors}"
  end
end
