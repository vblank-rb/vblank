# frozen_string_literal: true

require "test_helper"

# How the PlayStation's graphics chip lights a floor. It blends the light across each triangle
# itself (psx-spx, "GPU Render Polygon Commands"), which only its own build shows: every other
# build playing as the PlayStation draws a face a pixel at a time, as the interpreter does.
class TestPS1LitFloor < Minitest::Test
  # A floor in one color, lit more on its right than on its left. A place with a shading has
  # light to bend, so it keeps its perspective where the game names none.
  #
  # The interpreter's picture is the measure. The chip blends a colour smoothly where the
  # interpreter steps through the shading's levels, so a pixel can be a level from it
  # (.claude/dsl/places.md), and across the floor the two are less than a level apart. Drawn
  # straight, the chip blends the light over two triangles, and the floor is levels off.
  def test_a_floor_in_one_color_lit_left_to_right_keeps_to_the_shadings_levels
    assert_operator mean_levels_off(lit_floor_left_to_right), :<, 1.0
  end

  # The rule the PlayStation's page gives an author (Console::Answers::PS1::LOOK): a floor cut into
  # faces of 64 pixels or less on screen keeps its light drawn straight, which the floor in one face
  # does not.
  def test_a_floor_cut_into_small_faces_keeps_its_light_drawn_straight
    assert_operator mean_levels_off(lit_floor_left_to_right(perspective: :none)), :>, 3.0
    assert_operator mean_levels_off(lit_floor_left_to_right(cuts: 12, perspective: :none)), :<, 1.0
  end

  # How many levels of light, on average, the floor's pixels are from the interpreter's.
  private def mean_levels_off(program)
    screen = game_player.run(program, frames: 2).screen
    expected = VBlank::IR::Backends::Reference.new.run(program, frames: 2).screen
    levels_off = (100..155).step(5).flat_map do |y|
      (70..170).step(10).map { |x| ((screen.pixel(x, y) & 0x1F) - (expected.pixel(x, y) & 0x1F)).abs }
    end
    levels_off.sum.fdiv(levels_off.size)
  end

  # A floor from just past the viewer's feet to eight wholes off, in white, dark at its left
  # edge and lit at its right, under a shading of thirty-two greys. It is cut +cuts+ faces across
  # and as many deep, each with its share of the light.
  private def lit_floor_left_to_right(cuts: 1, perspective: nil)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      greys = (0..31).map { |k| rgb(k, k, k) }
      shading :fade, colors: greys, levels: (0..31).map { |level| (0..31).map { |k| k * level / 31 } }
      place :floor, shading: :fade do
        cuts.times do |row|
          far = 8.0 - (6.8 * row / cuts)
          near = 8.0 - (6.8 * (row + 1) / cuts)
          cuts.times do |column|
            left = -3.0 + (6.0 * column / cuts)
            right = -3.0 + (6.0 * (column + 1) / cuts)
            dim = column.fdiv(cuts)
            bright = (column + 1).fdiv(cuts)
            face point(left, -1.0, far), point(right, -1.0, far), point(right, -1.0, near), point(left, -1.0, near),
                 color: :white, light: [dim, bright, bright, dim]
          end
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      call = perspective ? { perspective: perspective } : {}
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye, **call
      end
    end
    builder.finalize_program
    builder.program
  end
end
