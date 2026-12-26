# frozen_string_literal: true

require "test_helper"
require "crowded_row_checks"

# The rows of a Sega Genesis screen with more sprites on them than it draws: 20 pieces of sprites,
# or 320 pixels of them (IR::Backends::CrowdedRows).
class TestCrowdedRowsOnTheGenesis < Minitest::Test
  include CrowdedRowChecks

  # Twenty pieces of 8×8 are all drawn; with a twenty-first, the one furthest back is not.
  def test_the_twenty_first_piece_on_a_row
    [20, 21].each do |count|
      test = self
      game = crowd_game(:genesis) do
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
      assert_equal(count == 20 ? [] : (50..57).to_a, crowded.map(&:line))
    end
  end

  # Ten bars 32 wide spend all 320 pixels. One more, 8 wide and in front, and the bar furthest back
  # loses its last 8. A bar half off the left edge spends its whole width all the same.
  def test_the_pixels_of_a_row_and_a_piece_off_the_edge
    [false, true].each do |one_more|
      test = self
      game = crowd_game(:genesis) do
        screen :tiled, allow_crowded_rows: true
        image(:bar, "#" => :red) { test.lit(32, 8).join("\n") }
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        sprite :bar, at: [-16, 80]
        9.times { |i| sprite :bar, at: [20 + (i * 32), 80] }
        sprite :dot, at: [310, 80] if one_more
        game_loop {}
      end
      placed = [shown(":bar", lit(32, 8), -16, 80, RED)] + (0...9).map { |i| shown(":bar", lit(32, 8), 20 + (i * 32), 80, RED) }
      placed << shown(":dot", lit(8, 8), 310, 80, GREEN) if one_more

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(one_more ? (80..87).to_a : [], crowded.map(&:line))
      next unless one_more

      assert_equal 328, crowded.first.total.pixels
      message = VBlank::IR::Backends::CrowdedRows.message(crowded.first, limit: limit, console_title: "Sega Genesis")
      assert_match(/Row 80 .*328 pixels of sprites across.*draws 320 pixels/m, message)
    end
  end

  # A sprite hidden or off the screen counts nothing, and pieces over the top edge count on the
  # lines they show on.
  def test_hidden_and_off_screen_sprites_and_the_top_edge
    [false, true].each do |one_more|
      test = self
      game = crowd_game(:genesis) do
        screen :tiled, allow_crowded_rows: true
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        20.times { |i| sprite :dot, at: [i * 12, -4] }
        gone = sprite :dot, at: [260, 0]
        gone.hide
        sprite :dot, at: [320, 0]
        sprite :dot, at: [-8, 0]
        sprite :dot, at: [280, 0] if one_more
        game_loop {}
      end
      placed = (0...20).map { |i| shown(":dot", lit(8, 8), i * 12, -4, GREEN) }
      placed << shown(":dot", lit(8, 8), 280, 0, GREEN) if one_more

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(one_more ? (0..3).to_a : [], crowded.map(&:line))
    end
  end

  # Two crowds in one game, on rows of their own, each named for what stands there.
  def test_two_crowds_in_one_game
    test = self
    game = crowd_game(:genesis) do
      screen :tiled
      image(:bar, "#" => :red) { test.lit(32, 8).join("\n") }
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      11.times { |i| sprite :bar, at: [i * 28, 30] }
      21.times { |i| sprite :dot, at: [i * 12, 150] }
      game_loop {}
    end
    crowded = VBlank::IR::Backends::Reference.new.run(game, frames: 3).crowded_rows

    assert_equal (30..37).to_a + (150..157).to_a, crowded.map(&:line)
    assert_equal [[":bar"], [":dot"]], [crowded.first.losing, crowded.last.losing]
  end

  private def limit = VBlank::IR::Backends::SpriteLines::Limit.of(VBlank::Console.described(:genesis))

  private def shown(name, art, x, y, color) = CrowdedRowChecks::Shown.new(name: name, art: art, x: x, y: y, color: color)
end
