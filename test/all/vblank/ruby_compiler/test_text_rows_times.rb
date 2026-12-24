# frozen_string_literal: true

require "test_helper"

# `["#" * 32] * 20`: Ruby's own text rows times a number, a known value a map is made from,
# wherever in the game it is written. Rows of tile numbers and letters, `[[1, "#"], ["#", 1]] * 2`,
# are the same.
class TestTextRowsTimes < Minitest::Test
  private def game_with_map_in_scene
    VBlank.game("ROWS", consoles: [game_console]) do
      screen :tiled
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      mode = 0
      scene(:title) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
      game_loop do
        call({ 0 => :title }, number: mode)
        mode += 1 if pressed(:start) # a write, so that mode is a number the game keeps
      end
    end
  end

  def test_rows_times_a_number_inside_a_scene_make_the_map
    shown = game_player.run(game_with_map_in_scene.program(console: game_console), frames: 3).screen.pixel(20, 20)

    assert_equal VBlank::Testing.shown(:white), shown
  end

  private def game_with_rows_of_numbers
    VBlank.game("NUMROWS", consoles: [game_console]) do
      screen :tiled
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:other, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile, "o" => :other
      mode = 0
      scene(:title) { background :pond, tiles: :set, map: [["#", "o", "#", "o"], ["o", "#", "o", "#"]] * 2 }
      game_loop do
        call({ 0 => :title }, number: mode)
        mode += 1 if pressed(:start) # a write, so that mode is a number the game keeps
      end
    end
  end

  def test_rows_of_letters_in_rows_times_a_number_make_the_map
    screen = game_player.run(game_with_rows_of_numbers.program(console: game_console), frames: 3).screen

    assert_equal [VBlank::Testing.shown(:white), VBlank::Testing.shown(:red)], [screen.pixel(4, 4), screen.pixel(12, 4)]
    assert_equal VBlank::Testing.shown(:white), screen.pixel(4, 20), "the third row is the first again"
  end
end
