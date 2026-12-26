# frozen_string_literal: true

require "test_helper"
require "crowded_build_checks"

class TestCrowdedSpriteRowsOnTheSuperNintendo < Minitest::Test
  include CrowdedBuildChecks

  private def console = :snes

  private def block_size = [16, 16]

  private def block_step = 14

  private def blocks_that_fit = 17

  private def pieces_past_limit = 33

  # Pieces a game gives can lie over each other, and each takes its own strips of a row: here a
  # picture 24 pixels wide puts up to 6 strips on a row where its width alone would put 3.
  def test_pieces_that_overlap_count_each_of_their_strips
    game = proc do
      screen :tiled
      image :fig, colors: %i[black red green],
                  pieces: [[0, 0, [1] * 256], [8, 0, [2] * 256], [4, 16, [1] * 256], [0, 8, [2] * 256]]
      9.times { |i| sprite :"fig#{i}", image: :fig, at: [i * 25, 32] }
      game_loop {}
    end

    assert_left_out_and_refused(game, /Row 32 of the screen holds 36 strips/)
  end

  # The build cuts the two sides of a picture lit on a band of rows at rows of their own, so a side
  # stands below the picture's box, on the rows of the blocks under it.
  def test_a_side_cut_below_the_picture_counts_on_the_rows_it_stands_on
    test = self
    game = proc do
      screen :tiled
      image(:man, "#" => :red, "." => :transparent) { Array.new(24) { |row| (10..22).cover?(row) ? "#" * 24 : "." * 24 }.join("\n") }
      image(:block, "#" => :green) { test.lit(24, 24).join("\n") }
      6.times { |i| sprite :"man#{i}", image: :man, at: [i * 36, 40] }
      10.times { |i| sprite :"block#{i}", image: :block, at: [(i * 23) % 216, 64] }
      game_loop {}
    end

    assert_left_out_and_refused(game, /Row 64 of the screen holds 36 strips/)
  end

  # The check stops the build of +game+ with a message that matches +says+, and a play of it loses
  # a pixel that would be seen.
  private def assert_left_out_and_refused(game, says)
    run = VBlank::IR::Backends::Reference.new.run(compiled(game), frames: 3)
    refute_empty run.crowded_row_messages, "the play loses nothing"

    finding = only_finding(game)
    assert_equal :error, finding.severity
    assert_match says, finding.message
  end

  # The build offers the changes a play offers: a narrower picture makes this row whole.
  def test_the_refusal_offers_the_changes_that_make_the_row_whole
    test = self
    game = proc do
      screen :tiled
      image(:man, "#" => :red) { test.lit(16, 16).join("\n") }
      18.times { |i| sprite :"man#{i}", image: :man, at: [(i * 13) % 224, 40] }
      game_loop {}
    end

    assert_match(/To fix this, try these changes\..*Make 2 of the wide sprites on this row narrower/, only_finding(game).message)
  end

  # A piece wholly off the left edge takes a place of the sprite table and nothing of a row. Two
  # lines that differ by such a piece alone hold one crowd, told once.
  def test_a_play_tells_one_crowd_once_beside_a_piece_off_the_screen
    test = self
    game = proc do
      screen :tiled
      image(:man, "#" => :red) { test.lit(16, 16).join("\n") }
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      19.times { |i| sprite :"man#{i}", image: :man, at: [(i * 12) % 224, 40] }
      sprite :above, image: :dot, at: [-8, 40]
      sprite :below, image: :dot, at: [-8, 48]
      game_loop {}
    end

    run = VBlank::IR::Backends::Reference.new.run(compiled(game), frames: 3)

    assert_equal 1, run.crowded_row_messages.size, run.crowded_row_messages.join("\n")
  end

  # Ninety halves of 8x16 are 180 pieces, and the sprite table holds 128.
  def test_sprites_past_the_sprite_table_stop_the_build
    test = self
    game = proc do
      screen :tiled
      image(:half, "#" => :red) { test.lit(8, 16).join("\n") }
      90.times { |i| sprite :"half#{i}", image: :half, at: [(i % 15) * 16, (i / 15) * 32] }
      game_loop {}
    end

    finding = only_finding(game)
    assert_equal :error, finding.severity
    assert_match(/take 180 places in the sprite table\. A Super Nintendo holds 128\./, finding.message)
  end
end
