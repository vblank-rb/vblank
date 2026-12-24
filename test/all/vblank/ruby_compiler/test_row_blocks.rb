# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A camera that chases a spot on each of two axes, one pass over an Array of rows that name a place, a target and an axis.
class RowCamera
  attr_reader :x, :y

  def initialize(x, y, least, most)
    @x = x
    @y = y
    @spot = [0, 0]
    @least = least
    @most = most
  end

  def at(spot_x, spot_y)
    @spot[0] = spot_x
    @spot[1] = spot_y
  end

  def follow
    @x = steered(@x, @spot[0] - 10, 0)
    @y = steered(@y, @spot[1] - 6, 1)
  end

  def steered(view, wanted, axis)
    room_to_go = ((wanted < view) && (view > @least[axis])) || ((wanted > view) && (view < @most[axis]))
    view += (wanted - view).clamp(-4, 4) if room_to_go
    view.clamp(@least[axis], @most[axis])
  end
end

class TestRowBlocks < Minitest::Test
  include RubyAnswers

  # Each pass goes four pixels toward the spot and holds there, on both axes.
  def test_rows_of_a_place_a_target_and_an_axis
    player = played_game(6, :compiled) do
      camera = RowCamera.new(5, 7, [0, 0], [50, 40])
      cx = 0
      cy = 0
      game_loop do
        camera.at(30, 25)
        camera.follow
        cx = camera.x + 0
        cy = camera.y + 0
      end
    end

    assert_equal [20, 19], %i[cx cy].map { |name| player[name] }
  end

  # A row holding a number the game keeps is taken apart into the block's names like any other row.
  def test_rows_of_two_with_a_kept_number
    player = played_game(3, :compiled) do
      kept = 5
      m = 0
      game_loop do
        [[kept, 3], [kept, 4]].each { |place, wanted| m += wanted + place }
        kept += 1 if pressed(:a) # a write, so that kept is a number the game keeps
      end
    end

    assert_equal 51, player[:m]
  end

  # A row with a number the game keeps and a sum of its own, three names for three items.
  def test_rows_of_three_with_a_sum
    player = played_game(2, :compiled) do
      kept = 5
      aim = [30, 25]
      m = 0
      game_loop do
        [[kept, aim[0] - 10, 0], [kept, aim[1] - 6, 1]].each { |place, wanted, axis| m += (wanted * 10) + axis + place }
        kept += 1 if pressed(:a) # a write, so that kept is a number the game keeps
      end
    end

    assert_equal 802, player[:m]
  end
end
