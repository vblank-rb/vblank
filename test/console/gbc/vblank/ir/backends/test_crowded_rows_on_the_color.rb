# frozen_string_literal: true

require "test_helper"
require "crowded_row_checks"

# The rows of a Game Boy Color screen with more sprites on them than it draws: 10 pieces of sprites
# (IR::Backends::CrowdedRows).
class TestCrowdedRowsOnTheColor < Minitest::Test
  include CrowdedRowChecks

  # Ten pieces are all drawn; with an eleventh, the one furthest back is not.
  def test_the_eleventh_piece_on_a_row
    [10, 11].each do |count|
      test = self
      game = crowd_game(:gbc) do
        screen :tiled, allow_crowded_rows: true
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        image(:back, "#" => :red) { test.lit(8, 8).join("\n") }
        sprite :back, at: [0, 50]
        (count - 1).times { |i| sprite :dot, at: [12 + (i * 12), 50] }
        game_loop {}
      end
      placed = [shown(":back", lit(8, 8), 0, 50, RED)] +
               (0...(count - 1)).map { |i| shown(":dot", lit(8, 8), 12 + (i * 12), 50, GREEN) }

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(count == 10 ? [] : (50..57).to_a, crowded.map(&:line))
      next if count == 10

      assert_equal [":back"], crowded.first.losing
      message = VBlank::IR::Backends::CrowdedRows.message(crowded.first, limit: limit, console_title: "Game Boy Color")
      assert_match(/Row 50 .*11 sprite pieces.*Game Boy Color draws 10 sprite pieces/m, message)
    end
  end

  # A sprite hidden or off the screen counts nothing, and pieces over the top edge count on the
  # lines they show on.
  def test_hidden_and_off_screen_sprites_and_the_top_edge
    [false, true].each do |one_more|
      test = self
      game = crowd_game(:gbc) do
        screen :tiled, allow_crowded_rows: true
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        10.times { |i| sprite :dot, at: [i * 12, -4] }
        gone = sprite :dot, at: [130, 0]
        gone.hide
        sprite :dot, at: [160, 0]
        sprite :dot, at: [-8, 0]
        sprite :dot, at: [140, 0] if one_more
        game_loop {}
      end
      placed = (0...10).map { |i| shown(":dot", lit(8, 8), i * 12, -4, GREEN) }
      placed << shown(":dot", lit(8, 8), 140, 0, GREEN) if one_more

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(one_more ? (0..3).to_a : [], crowded.map(&:line))
    end
  end

  private def limit = VBlank::IR::Backends::SpriteLines::Limit.of(VBlank::Console.described(:gbc))

  private def shown(name, art, x, y, color) = CrowdedRowChecks::Shown.new(name: name, art: art, x: x, y: y, color: color)
end
