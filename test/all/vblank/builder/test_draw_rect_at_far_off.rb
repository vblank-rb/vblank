# frozen_string_literal: true

require "test_helper"
require "differential"

# A rectangle whose left edge the game works out can be anywhere in the range of a number. One past
# the right edge of the screen draws nothing, however far past, and adding its width to a left edge
# at the top of the range must not wrap round to look like a rectangle on the screen.
class TestDrawRectAtFarOff < Minitest::Test
  include Differential

  def test_a_rectangle_at_the_top_of_the_number_range_draws_nothing
    [2_147_483_647, 2_147_483_646, 2_147_483_600, 1_000_000].each do |across|
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        left = across
        game_loop do
          left += 1 if pressed(:a) # a write, so that left is a number the game keeps
          clear_screen :black
          draw_rect_at left, 22, 2, 1, :white
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "FAR")
    end
  end

  # The width is added to the left edge only where the sum stays a number: a width near the top of
  # the range, from a left edge on the screen, fills to the edge of the screen.
  def test_a_rectangle_of_a_huge_width_fills_to_the_edge_of_the_screen
    [2_147_483_600, 2_147_483_647, 1_000_000].each do |wide|
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        across = wide
        game_loop do
          across += 1 if pressed(:a) # a write, so that across is a number the game keeps
          clear_screen :black
          draw_rect_at 100, 20, across, 4, :white
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "WIDE")
    end
  end

  def test_a_rectangle_of_a_width_below_nothing_draws_nothing
    [0, -1, -2_147_483_648].each do |wide|
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        across = wide
        left = -2_147_483_640
        game_loop do
          left += 1 if pressed(:a) # a write, so that left is a number the game keeps
          across += 1 if pressed(:a) # a write, so that across is a number the game keeps
          clear_screen :black
          draw_rect_at 100, 20, across, 4, :white
          draw_rect_at left, 30, across, 4, :white
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "NONE")
    end
  end

  def test_a_rectangle_at_the_top_of_the_range_on_a_tear_free_screen_draws_nothing
    [[2_147_483_645, 20], [20, 2_147_483_645], [2_147_483_647, 2_147_483_647]].each do |across, down|
      b = Builder.new
      b.instance_eval do
        screen :bitmap, tear_free: true
        left = across
        top = down
        game_loop do
          left += 1 if pressed(:a) # a write, so that left is a number the game keeps
          top += 1 if pressed(:a) # a write, so that top is a number the game keeps
          clear_screen :black
          draw_rect_at left, top, 6, 4, :white
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "PAGED")
    end
  end

  # The area drawing is held to is written into the game, and its size can be as large.
  def test_an_area_of_a_huge_or_negative_size_is_held_to_the_screen
    [[100, 20, 2_147_483_647, 4], [100, 20, 4, 2_147_483_647],
     [-2_147_483_640, 20, -100, 4], [100, -2_147_483_640, 4, -100]].each do |area|
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        game_loop do
          clear_screen :black
          inside(*area) { fill_rect 0, 0, 240, 160, :white }
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "AREA")
    end
  end

  def test_a_rectangle_at_the_top_of_the_range_in_y_draws_nothing
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      top = 2_147_483_645
      game_loop do
        top += 1 if pressed(:a) # a write, so that top is a number the game keeps
        clear_screen :black
        draw_rect_at 20, top, 6, 4, :white
      end
    end
    b.finalize_program

    assert_backends_agree(b.program, frames: 3, name: "DOWN")
  end
end
