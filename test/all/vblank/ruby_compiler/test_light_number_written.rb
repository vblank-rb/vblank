# frozen_string_literal: true

require "test_helper"
require "library_walk_packs"

# `light.radius = n` and `light.dark = n` in game code change the light's own numbers, as the
# light's readers name them.
class TestLightNumberWritten < Minitest::Test
  private def light_game
    VBlank.game("LIGHT", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 40, dark: 75
      pass = 0
      game_loop do
        pass += 1
        light.radius = 0 if pass == 3
        light.dark = 100 if pass == 6
      end
    end
  end

  private def pixel_after(frames) = game_player.run(light_game.program(console: :gba), frames: frames).screen.pixel(140, 80)

  def test_a_radius_written_in_game_code_shrinks_the_light
    lit = pixel_after(2)

    assert_equal VBlank::Testing.shown(:white), lit, "inside the light at first"
    refute_equal lit, pixel_after(5), "outside it once the radius is 0"
  end

  def test_a_dark_written_in_game_code_darkens_what_is_outside_the_light
    outside = pixel_after(5)

    refute_equal outside, pixel_after(8), "darker once the dark is 100"
  end

  def test_a_verb_of_the_library_writes_known_numbers_to_a_light
    game = VBlank.game("LIGHT", consoles: %i[gba], plain_ruby: :compiled) do
      uses LibraryWalkPacks::WritesLightNumbers
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      dim_the_light_fully
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:black), game_player.run(game.program(console: :gba), frames: 3).screen.pixel(140, 80)
  end
end
