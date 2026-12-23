# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A background handle (DSL::Background) is written as game code, so the compiler walks its methods
# where a game calls them. Each test is a small game that does one thing with a background and
# plays it on the interpreter, asserting what the screen shows.
class TestLibraryBackgroundHandle < Minitest::Test
  include CompiledGame

  private def rgb5(red, green, blue) = red | (green << 5) | (blue << 10)

  # `draw_with` marks the background as recolourable through a builder hook whose node the handle
  # keeps (`@colors_node = make_background_recolorable(name)`), and writes the lists into it.
  def test_a_background_drawn_with_another_list_shows_it
    gray = rgb5(20, 20, 20)
    program = compiled_game("RECOLOURED") do
      screen :tiled
      colors :city, [:transparent, gray]
      image(:city_art, colors: :city, width: 8, height: 8, places: Array.new(64, 1))
      tiles :city_tiles, "#" => :city_art
      city = background :city_layer, tiles: :city_tiles, map: Array.new(4) { "#" * 32 }
      walk = color_walk(:city, from: :black, steps: 20)
      step = 0
      game_loop do
        city.draw_with walk, showing: step
        step += 1 if step < 10
      end
    end
    seen = game_player.run(program, frames: 16)

    assert_equal VBlank::Testing.shown(rgb5(10, 10, 10)), seen.screen.pixel(4, 4)
  end
end
