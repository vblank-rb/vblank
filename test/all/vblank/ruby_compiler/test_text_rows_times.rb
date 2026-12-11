# frozen_string_literal: true

require "test_helper"

# `["#" * 32] * 20`: Ruby's own text rows times a number, a known value a map is made from,
# wherever in the game it is written.
class TestTextRowsTimes < Minitest::Test
  private def game_with_map_in_scene
    VBlank.game("ROWS", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      mode = var :mode, 0
      scene(:title) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
      game_loop { call({ 0 => :title }, number: mode) }
    end
  end

  def test_rows_times_a_number_inside_a_scene_make_the_map
    shown = game_player.run(game_with_map_in_scene.program(console: game_console), frames: 3).screen.pixel(20, 20)

    assert_equal VBlank::Testing.shown(:white), shown
  end
end
