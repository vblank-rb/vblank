# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The shapes a place's block names, drawn on every run that plays games as the Advance. The
# PlayStation's twin is test/console/ps1/vblank/dsl/test_shapes_on_the_playstation.rb.
class TestShapesOnTheAdvance < Minitest::Test
  include ShapeGames::ShapeTests

  # A screen on the Advance has so many colors, so a lit side is darkened in eight steps: the
  # near side of a box keeps seven of them and its left side six.
  def test_a_lit_side_is_darkened_in_eight_steps
    near, left = %i[front left].map do |view|
      picture(ShapeGames.seen_from(view) { box size: 2.0, color: :red }).pixel(120, 80) & 0x1F
    end

    assert_equal [27, 23], [near, left]
  end

  # ...and a ball's shades of one color are a few.
  def test_a_ball_takes_few_colors
    screen = picture(ShapeGames.seen { ball radius: 1.5, sides: 32, color: :white })
    colors = (40...200).step(2).flat_map { |x| (20...140).step(2).map { |y| screen.pixel(x, y) } }.uniq

    assert_includes 4..8, colors.length, "black and at most seven shades: #{colors}"
  end
end
