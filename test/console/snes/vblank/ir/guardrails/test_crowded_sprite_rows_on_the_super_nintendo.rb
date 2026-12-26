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

  # The Super Nintendo's build cuts pictures in ways of its own. A check that needs the cuts waits
  # for that build, so the game is lowered once, and it stops the build as it would before it.
  def test_the_check_waits_for_the_build_rather_than_lower_the_game_itself
    game = row_of_blocks(blocks_that_fit + 1)
    evaluated = compiled_game(options: VBlank::Cartridge::Options.new(console: console), &game)

    before = VBlank::IR::ProgramChecks.findings_before_build!(evaluated.program, checks: evaluated.checks(cartridge: true))

    assert_equal [LEFT_OUT], before.waiting.map { |check| check.class::NAME }
    assert_equal :not_lowered, evaluated.program.sprite_pieces_built_on(:snes) { :not_lowered }

    err = StringIO.new
    assert_raises(VBlank::StoppedByChecks) { VBlank.build("CROWD", console: console, out: StringIO.new, err: err, &game) }
    assert_includes err.string, only_finding(game).message
  end

  # Nothing here can pass a limit, so there is nothing to ask the build.
  def test_the_check_of_a_game_that_cannot_pass_a_limit_does_not_wait
    evaluated = compiled_game(options: VBlank::Cartridge::Options.new(console: console), &row_of_blocks(2))

    before = VBlank::IR::ProgramChecks.findings_before_build!(evaluated.program, checks: evaluated.checks(cartridge: true))

    assert_empty before.waiting
    assert_equal :not_lowered, evaluated.program.sprite_pieces_built_on(:snes) { :not_lowered }
  end

  # The cuts the check reads are the ones the build made, so a whole build lowers the game once,
  # where the check warns and where it refuses.
  def test_a_whole_build_that_warns_of_a_row_lowers_the_game_once
    test = self
    count = blocks_that_fit + 1
    game = proc do
      screen :tiled
      image(:man, "#" => :red) { test.lit(16, 16).join("\n") }
      men = Array.new(count) { |i| sprite :"man#{i}", image: :man, at: [(i * 13) % 224, 40] }
      game_loop { men.first.x += 1 }
    end

    err = StringIO.new
    lowered = lowerings { VBlank.build("CROWD", console: console, out: StringIO.new, err: err, &game) }

    assert_match(/Row 40\b/, err.string)
    assert_equal 1, lowered
  end

  def test_a_whole_build_that_refuses_a_row_lowers_the_game_once
    game = row_of_blocks(blocks_that_fit + 1)

    lowered = lowerings do
      assert_raises(VBlank::StoppedByChecks) do
        VBlank.build("CROWD", console: console, out: StringIO.new, err: StringIO.new, &game)
      end
    end

    assert_equal 1, lowered
  end

  # The check refuses the table before the build's own warning of it would help, so it is told once.
  def test_a_full_sprite_table_the_check_refuses_is_told_once
    test = self
    game = proc do
      screen :tiled
      image(:wide, "#" => :red) { test.lit(24, 16).join("\n") }
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      9.times { |i| sprite :"wide#{i}", image: :wide, at: [(i % 9) * 24, 0] }
      102.times { |i| sprite :"dot#{i}", image: :dot, at: [(i % 17) * 14, 24 + ((i / 17) * 24)] }
      game_loop {}
    end

    err = StringIO.new
    assert_raises(VBlank::StoppedByChecks) { VBlank.build("CROWD", console: console, out: StringIO.new, err: err, &game) }

    assert_match(/places in the sprite table/, err.string)
    refute_match(/rows of the sprite table/, err.string)
  end

  # A block lit all over stands on the grid however the build cuts, so two rows of blocks that do
  # not meet cannot pass a limit, and the check builds nothing to learn that.
  def test_rows_of_full_blocks_that_do_not_meet_need_no_build
    test = self
    program = compiled(proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(16, 16).join("\n") }
      24.times { |i| sprite :"block#{i}", image: :block, at: [(i % 12) * 18, 40 + ((i / 12) * 20)] }
      game_loop {}
    end)

    found = nil
    lowered = lowerings { found = VBlank::IR::Guardrails::Checks::CrowdedSpriteRows.new.detect(program) }

    assert_empty found
    assert_equal 0, lowered
  end

  # How many times the block lowers a game for the Super Nintendo.
  private def lowerings(&block)
    count = 0
    TracePoint.new(:call) { count += 1 }.enable(target: VBlank::IR::Backends::SNES.instance_method(:build), &block)
    count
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
