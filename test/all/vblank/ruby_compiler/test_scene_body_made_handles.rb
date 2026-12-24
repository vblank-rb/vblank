# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A handle a scene's own lines make (a background it puts up) and then tells to do something
# (`draw_with`) is no local of the game block, yet the walk must reach it where the verb writes
# the handle's fields.
class TestSceneBodyMadeHandles < Minitest::Test
  include CompiledGame

  private def rgb5(red, green, blue) = red | (green << 5) | (blue << 10)

  def test_a_background_a_scene_makes_is_told_to_draw_with_its_own_colours
    gray = rgb5(20, 20, 20)
    program = compiled_game("SCENEWALL") do
      screen :tiled
      colors :city, [:transparent, gray]
      colors :dusk, [:transparent, 0]
      image(:city_art, colors: :city, width: 8, height: 8, places: Array.new(64, 1))
      tiles :city_tiles, "#" => :city_art
      state = 0
      scene :town do
        wall = background :wall, tiles: :city_tiles, map: Array.new(4) { "#" * 32 }
        wall.draw_with :own
      end
      game_loop do
        call({ 0 => :town }, number: state)
        state += 1 if pressed(:start) # a write, so that state is a number the game keeps
      end
    end
    seen = game_player.run(program, frames: 4)

    assert_equal VBlank::Testing.shown(gray), seen.screen.pixel(4, 4)
  end
end
