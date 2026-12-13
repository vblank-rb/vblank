# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A light's `shape` built by the plain Ruby compiler, played by each console that has a light (the Advance and the
# PlayStation; this module is played by both files).
module LightShapeTests
  include RubyAnswers

  WHITE = VBlank::Graphics::Color.resolve(:white)

  # The block is asked for each row as the screen is drawn, as a bend's is: here each
  # row is the circle of the row above, as wide as the radius the game changes on that
  # pass. The light grows a pixel a pass, so each pass lights more.
  def test_a_light_s_shape_reads_the_numbers_the_game_changes
    # The first frame is shown before the light is drawn: the whole room is lit.
    lit = lit_pixels_each_pass(12) { LightShapeTests.circling_light(self) }.drop(1)
    assert_equal lit.sort.uniq, lit, "each pass must light more"
  end

  # A test of the row in the shape is the game's, worked out on each row: narrow above row 80 and wide below.
  def test_a_light_s_shape_tests_its_row
    program = built_program(:compiled) do
      LightShapeTests.lit_room(self)
      light = spotlight at: [120, 80], radius: 30, dark: 100
      light.shape { |row| row < 80 ? 10 : 30 }
      game_loop { wait_vblank }
    end
    screen = game_player.run(program, frames: 3).screen
    assert_equal [false, true], [screen.pixel(140, 40) == WHITE, screen.pixel(140, 120) == WHITE]
  end

  # A shape that gives a row's two edges, [left, right], worked out from the light's middle: 10 on
  # a side above row 80 and 30 below.
  def test_a_light_s_shape_gives_two_edges_the_game_works_out
    program = built_program(:compiled) do
      LightShapeTests.lit_room(self)
      light = spotlight at: [120, 80], radius: 30, dark: 100
      light.shape { |row| [light.x - (row < 80 ? 10 : 30), light.x + (row < 80 ? 10 : 30)] }
      game_loop { wait_vblank }
    end
    screen = game_player.run(program, frames: 3).screen
    assert_equal [false, true, true, false],
                 [screen.pixel(140, 40) == WHITE, screen.pixel(140, 120) == WHITE,
                  screen.pixel(100, 120) == WHITE, screen.pixel(160, 120) == WHITE]
  end

  # A room all white.
  def self.lit_room(game)
    game.instance_eval do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
    end
  end

  # A light whose shape is the circle of the row above, growing a pixel a pass.
  def self.circling_light(game)
    lit_room(game)
    game.instance_eval do
      light = spotlight at: [120, 80], radius: 30, dark: 100
      light.shape { |row| light.circle((row - 1).clamp(0, 159)) }
      game_loop do
        light.radius.store!(light.radius + 1) if light.radius < 50
      end
    end
  end

  # How many pixels of the screen are lit after each of +frames+ frames.
  private def lit_pixels_each_pass(frames, &game)
    seen = []
    player = game_player
    player.each_vblank do
      screen = player.screen
      seen << (0...160).sum { |y| (0...240).count { |x| screen.pixel(x, y) == WHITE } }
    end
    player.run(built_program(:compiled, &game), frames: frames)
    seen
  end
end

class TestLightShapesOnTheAdvance < Minitest::Test
  include LightShapeTests
end
