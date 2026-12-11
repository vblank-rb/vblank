# frozen_string_literal: true

require "test_helper"

# A light's shape that reads a local of setup the game changes. The local is a variable of the game,
# declared before the shape is recorded: declared while it is recorded, it would be taken as a
# variable the shape declares itself, which starts every row afresh.
class TestLightShapeReadsPlayedLocal < Minitest::Test
  private def room
    VBlank.game("SHAPED", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 40, dark: 100
      reach = 10
      once_a_frame { reach += 5 }
      light.shape { |row| reach - (row - light.y).abs }
      game_loop {}
    end
  end

  def test_a_shape_reading_a_number_the_game_changes_builds
    program = room.program(console: :gba)

    assert_kind_of VBlank::IR::Nodes::Program, program
  end

  def test_the_light_widens_as_the_number_grows
    program = room.program(console: :gba)
    narrow = Reference.new.run(program, frames: 2).screen
    wide = Reference.new.run(program, frames: 6).screen

    assert_operator wide.pixel(150, 80), :!=, narrow.pixel(150, 80), "thirty to the right is lit once the number has grown"
  end
end
