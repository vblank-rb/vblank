# frozen_string_literal: true

require "test_helper"
require "crowded_row_checks"

# A man of the board, drawn as a sprite of its own for each thing of an Array.
CrowdMan = Struct.new(:x, :y) do
  drawn_as :man
end

# The rows of a Super Nintendo screen with more sprites on them than it draws: 32 pieces of
# sprites, or 34 strips of 8 pixels (IR::Backends::CrowdedRows).
class TestCrowdedRowsOnTheSuperNintendo < Minitest::Test
  include CrowdedRowChecks

  # A man lit on rows 10 to 22 of 24 has his right side cut from row 10, two lines below his box,
  # so six of them add a strip each, on lines 64 and 65, to the thirty of ten full blocks under
  # them. The blocks are declared last, so they are in front and lose those two lines.
  def test_the_rows_a_crowd_loses_and_what_stands_there
    game, placed = men_over_blocks
    crowded = assert_crowded_rows_match_picture(game, placed)

    assert_equal [64, 65], crowded.map(&:line)
    row = crowded.first
    assert_equal 36, row.total.strips
    assert_equal({ ":man" => 6, ":block" => 30 }, row.taken.transform_values(&:strips))
    assert_equal [":block"], row.losing
    message = VBlank::IR::Backends::CrowdedRows.message(row, limit: limit, console_title: "Super Nintendo")
    assert_match(/Row 64\b.*36 strips.*34 strips.*:block \(30 strips\) and :man \(6 strips\)\. So :block loses/m, message)
  end

  # Seventeen squares of 16×16 are 34 strips: all drawn, nothing said.
  def test_a_row_at_the_limit_of_strips_says_nothing
    game = crowd_game(:snes) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 16] * 16).join("\n") }
      17.times { |i| sprite :square, at: [i * 14, 100] }
      game_loop {}
    end

    assert_empty Reference.new.run(game, frames: 3).crowded_rows
  end

  # A thirty-fifth strip, of a dot in front: the dot loses it.
  def test_one_strip_past_the_limit
    test = self
    game = crowd_game(:snes) do
      screen :tiled, allow_crowded_rows: true
      image(:square, "#" => :red) { test.lit(16, 16).join("\n") }
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      17.times { |i| sprite :square, at: [i * 14, 100] }
      sprite :dot, at: [240, 104]
      game_loop {}
    end
    placed = (0...17).map { |i| shown(":square", lit(16, 16), i * 14, 100, RED) } + [shown(":dot", lit(8, 8), 240, 104, GREEN)]

    crowded = assert_crowded_rows_match_picture(game, placed)
    assert_equal (104..111).to_a, crowded.map(&:line)
  end

  # Thirty-two pieces are all drawn; with a thirty-third, the one furthest back is not.
  def test_the_thirty_third_piece_on_a_row
    [32, 33].each do |count|
      test = self
      game = crowd_game(:snes) do
        screen :tiled, allow_crowded_rows: true
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        image(:back, "#" => :red) { test.lit(8, 8).join("\n") }
        sprite :back, at: [0, 50]
        (count - 1).times { |i| sprite :dot, at: [8 + (i * 7), 50] }
        game_loop {}
      end
      placed = [shown(":back", lit(8, 8), 0, 50, RED)] +
               (0...(count - 1)).map { |i| shown(":dot", lit(8, 8), 8 + (i * 7), 50, GREEN) }

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(count == 32 ? [] : (50..57).to_a, crowded.map(&:line))
    end
  end

  # A sprite hidden, one off the right and one off the left count nothing; squares over the top edge
  # count on the lines they show on. One more dot is then lost, on those lines alone.
  def test_hidden_and_off_screen_sprites_and_the_top_edge
    [false, true].each do |one_more|
      test = self
      game = crowd_game(:snes) do
        screen :tiled, allow_crowded_rows: true
        image(:square, "#" => :red) { test.lit(16, 16).join("\n") }
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        17.times { |i| sprite :square, at: [i * 14, -8] }
        gone = sprite :dot, at: [240, 0]
        gone.hide
        sprite :dot, at: [256, 0]
        sprite :dot, at: [-8, 0]
        sprite :dot, at: [240, 0] if one_more
        game_loop {}
      end
      placed = (0...17).map { |i| shown(":square", lit(16, 16), i * 14, -8, RED) }
      placed << shown(":dot", lit(8, 8), 240, 0, GREEN) if one_more

      crowded = assert_crowded_rows_match_picture(game, placed)
      assert_equal(one_more ? (0..7).to_a : [], crowded.map(&:line))
    end
  end

  # Two crowds in one game, on rows of their own, each named for what stands there.
  def test_two_crowds_in_one_game
    test = self
    game = crowd_game(:snes) do
      screen :tiled
      image(:square, "#" => :red) { test.lit(16, 16).join("\n") }
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      18.times { |i| sprite :square, at: [i * 14, 30] }
      34.times { |i| sprite :dot, at: [i * 7, 150] }
      game_loop {}
    end
    crowded = Reference.new.run(game, frames: 3).crowded_rows

    assert_equal (30..45).to_a + (150..157).to_a, crowded.map(&:line)
    assert_equal [[":square"], [":dot"]], [crowded.first.losing, crowded.last.losing]
  end

  # The things of an Array are named for the Array, and letters are the text.
  def test_an_arrays_things_and_text_are_named
    test = self
    game = crowd_game(:snes) do
      screen :tiled
      image(:man, "#" => :red) { test.lit(16, 16).join("\n") }
      draw_text "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789", 8, 104, :white
      men = Array.new(capacity: 8)
      8.times { |i| men << CrowdMan.new(i * 20, 100) }
      game_loop {}
    end
    row = Reference.new.run(game, frames: 3).crowded_rows.find { |each| each.line == 104 }

    assert_equal ["the Array `men`", "the text"], row.taken.keys.sort
  end

  private def limit = VBlank::IR::Backends::SpriteLines::Limit.of(VBlank::Console.described(:snes))

  private def shown(name, art, x, y, color) = CrowdedRowChecks::Shown.new(name: name, art: art, x: x, y: y, color: color)

  # Six men lit on rows 10 to 22 at y 40 over ten full blocks of 24×24 at y 64. These sprites
  # never hide or move, so the build stops on their rows unless the screen allows them.
  private def men_over_blocks
    man = oval(24, 24, 10, 22)
    block = lit(24, 24)
    test = self
    game = crowd_game(:snes) do
      screen :tiled, allow_crowded_rows: true
      image(:block, "#" => :green, "." => :transparent) { test.lit(24, 24).join("\n") }
      image(:man, "#" => :red, "." => :transparent) { man.join("\n") }
      6.times { |i| sprite :man, at: [i * 24, 40] }
      10.times { |i| sprite :block, at: [i * 24, 64] }
      game_loop {}
    end
    placed = (0...6).map { |i| shown(":man", man, i * 24, 40, RED) } + (0...10).map { |i| shown(":block", block, i * 24, 64, GREEN) }
    [game, placed]
  end

  private def oval(wide, tall, first, last)
    middle = (first + last + 1) / 2.0
    (0...tall).map do |y|
      (0...wide).map do |x|
        across = (x + 0.5 - (wide / 2.0)) / (wide / 2.0)
        down = (y + 0.5 - middle) / ((last - first + 1) / 2.0)
        (across * across) + (down * down) <= 1 ? "#" : "."
      end.join
    end
  end
end
