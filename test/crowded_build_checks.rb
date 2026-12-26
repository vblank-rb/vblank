# frozen_string_literal: true

require "crowded_row_checks"

# A thing of an Array, drawn as a sprite.
BuildCrowdMan = Struct.new(:x, :y) do
  drawn_as :man
end

# A scene that draws +count+ letters on one row, +step+ pixels apart, under a test of its count of
# passes, which the build cannot read.
class BuildCrowdWords < VBlank::Scene
  def initialize(count, step)
    @count = count
    @step = step
    @passes = 0
  end

  def update
    @passes += 1
    @count.times { |i| draw_text "A", i * @step, 40, :white if @passes > 500 }
  end
end

# What a build says of a row of the screen with more sprites than the console draws
# (IR::Guardrails::Checks::CrowdedSpriteRows), held to the picture of the console's cartridge. A
# class includes this and gives its console (#console), the size of the picture it crowds a row
# with (#block_size), how far apart they stand (#block_step), how many of those fit on a row
# (#blocks_that_fit), and how many pieces of 8x8 go past the console's count (#pieces_past_limit).
module CrowdedBuildChecks
  include CrowdedRowChecks

  LEFT_OUT = VBlank::IR::Guardrails::Checks::CrowdedSpriteRows::NAME

  def test_a_row_that_always_loses_pieces_stops_the_build
    game = row_of_blocks(blocks_that_fit + 1)

    finding = only_finding(game)
    assert_equal :error, finding.severity
    assert_match(/Row 40\b.*#{title} draws/, finding.message)
    assert_match(/:block.*These sprites never hide and never move/, finding.message)
    assert_match(/allow_crowded_rows: true/, finding.message)
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("CROWD", console: console, out: StringIO.new, err: StringIO.new, &game)
    end
    assert_kind_of VBlank::BuildError, error
  end

  # The same row allowed: it builds, nothing is said, and the picture lacks pixels of the blocks.
  def test_the_allowed_row_builds_and_the_picture_lacks_pixels
    count = blocks_that_fit + 1
    game = compiled(row_of_blocks(count, allowed: true))

    assert_empty findings(row_of_blocks(count, allowed: true))
    screen = game_player.run(game, frames: 3).screen
    width = VBlank::Console.described(console).screen_width
    columns = (0...count).flat_map { |i| ((i * block_step)...((i * block_step) + block_size.first)).to_a }.uniq
    refute_empty(columns.select { |x| x < width }.reject { |x| screen.pixel(x, 44) == RED })
    refute_empty(VBlank::IR::Backends::Reference.new.run(game, frames: 3).crowded_rows.reject { |row| row.losing.empty? })
  end

  def test_a_row_at_the_limit_says_nothing
    assert_empty findings(row_of_blocks(blocks_that_fit))
  end

  # The sprite declared first is the one furthest back, which loses its place on the row. It stands
  # exactly under another, so no pixel that a player would see is lost.
  def test_a_row_that_loses_only_covered_pixels_says_nothing
    test = self
    count = pieces_past_limit - 1
    step = piece_step
    game = proc do
      screen :tiled
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      image(:under, "#" => :red) { test.lit(8, 8).join("\n") }
      sprite :under, at: [step, 40]
      count.times { |i| sprite :"dot#{i}", image: :dot, at: [i * step, 40] }
      game_loop {}
    end

    assert_empty findings(game)
    screen = game_player.run(compiled(game), frames: 3).screen
    (0...count).each { |i| assert_equal GREEN, screen.pixel((i * step) + 3, 44), "dot #{i}" }
    refute_empty crowded_in(game), "the row is past the count"
  end

  # The one furthest back draws only on rows the others do not reach, so the rows past the count
  # lose only see-through pixels of it.
  def test_a_row_that_loses_only_see_through_pixels_says_nothing
    test = self
    count = pieces_past_limit - 1
    step = piece_step
    game = proc do
      screen :tiled
      image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
      image(:high, "#" => :red, "." => :transparent) { (["########"] * 4 + ["........"] * 4).join("\n") }
      sprite :high, at: [step, 36]
      count.times { |i| sprite :"dot#{i}", image: :dot, at: [i * step, 40] }
      game_loop {}
    end

    assert_empty findings(game)
    screen = game_player.run(compiled(game), frames: 3).screen
    assert_equal RED, screen.pixel(step + 3, 37)
    refute_empty crowded_in(game), "the row is past the count"
  end

  # A sprite that is shown in one of two pictures stops the build only where each of the two loses
  # pixels a player would see.
  def test_a_sprite_of_two_pictures_must_lose_pixels_in_each
    test = self
    count = pieces_past_limit - 1
    step = piece_step
    game = lambda do |second|
      proc do
        screen :tiled
        image(:dot, "#" => :green) { test.lit(8, 8).join("\n") }
        image(:full, "#" => :red) { test.lit(8, 8).join("\n") }
        image(:other, "#" => :blue, "." => :transparent) { second.join("\n") }
        one = sprite :one, at: [step * count, 36], facing: { up: :full, down: :other }
        count.times { |i| sprite :"dot#{i}", image: :dot, at: [i * step, 40] }
        frames = 0
        game_loop do
          frames += 1
          one.face(:down) if frames > 60
        end
      end
    end
    see_through_below = ["########"] * 4 + ["........"] * 4
    assert_equal :warning, only_finding(game.call(see_through_below)).severity
    assert_equal :error, only_finding(game.call(["########"] * 8)).severity
  end

  # Of a sprite's two pictures only the taller reaches the row of the blocks. It is the one counted
  # there, though the other is the first.
  def test_a_row_that_only_one_picture_of_a_sprite_reaches_is_told
    test = self
    count = blocks_that_fit
    step = block_step
    size = block_size
    game = proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(*size).join("\n") }
      image(:wide, "#" => :green) { test.lit(24, 8).join("\n") }
      image(:tall, "#" => :green) { test.lit(8, 24).join("\n") }
      sprite :one, at: [step * count, 40], facing: { up: :wide, down: :tall }
      count.times { |i| sprite :"block#{i}", image: :block, at: [i * step, 56] }
      game_loop {}
    end

    assert_match(/Row 56\b/, only_finding(game).message)
  end

  # One sprite of the row can move, or hide: the build cannot know that the row stays so.
  def test_a_row_with_a_sprite_that_can_move_or_hide_is_only_warned_of
    %i[move hide].each do |what|
      finding = only_finding(row_with_a_changing_sprite(what))

      assert_equal :warning, finding.severity, what
      assert_match(/Row 40\b.*can hold.*can lose pieces there.*allow_crowded_rows: true/, finding.message)
      refute_match(/never hide/, finding.message)
    end
  end

  # A sprite hidden from the start, and the things of an Array, are not counted by the build.
  def test_a_hidden_sprite_and_an_arrays_things_are_not_counted
    test = self
    count = blocks_that_fit
    step = block_step
    wide, tall = block_size
    game = proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      image(:man, "#" => :red) { test.lit(wide, tall).join("\n") }
      count.times { |i| sprite :"block#{i}", image: :block, at: [i * step, 40] }
      sprite :late, image: :block, at: [count * step, 40], shown: false
      men = Array.new(capacity: 4)
      4.times { |i| men << BuildCrowdMan.new(i * step, 40) }
      game_loop {}
    end

    assert_empty findings(game)
  end

  # Text under a test the build cannot read counts as able to show, and so only warns.
  def test_text_under_a_test_is_only_warned_of
    count = pieces_past_limit
    step = piece_step
    game = proc do
      screen :tiled
      words = scene BuildCrowdWords, count, step
      game_loop { words.update }
    end

    found = findings(game)
    assert_equal [:warning], found.map(&:severity)
    assert_match(/Row 4\d\b.*the text.*into a `canvas`.*put at most \d+ letters on this row/, found.first.message)
  end

  # Each scene is counted by its own sprites with those of no scene: two scenes' sprites never
  # stand together.
  def test_each_scene_is_counted_by_its_own_sprites
    half = (blocks_that_fit / 2) + 1
    assert_empty findings(two_scenes(half, half, shared: 0))

    found = findings(two_scenes(blocks_that_fit - 2, 1, shared: 3))
    assert_equal [:error], found.map(&:severity)
    assert_match(/Row 40\b/, found.first.message)
  end

  # A scene's own words stand in the sprite table in front of the sprites every scene shows, so a
  # sprite of those has a place of its own in each scene's table.
  def test_scenes_with_words_of_their_own_each_read_a_row_they_share
    test = self
    count = blocks_that_fit + 1
    step = block_step
    wide, tall = block_size
    game = proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      count.times { |i| sprite :block, at: [i * step, 40] }
      state = var :state, 0
      scene(:one) { draw_text "ABCDEFGH", 0, 100, :white }
      scene(:two) { draw_text "A", 0, 120, :white }
      game_loop do
        case state
        when 0 then call :one
        when 1 then call :two
        end
      end
    end

    found = findings(game)
    refute_empty found
    found.each { |finding| assert_match(/Row 40\b.*On this row: :block/, finding.message) }
  end

  # Something that can cover sprites or change what is behind them leaves the build unsure.
  def test_a_fade_leaves_the_build_unsure
    test = self
    count = blocks_that_fit + 1
    step = block_step
    wide, tall = block_size
    game = proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      count.times { |i| sprite :"block#{i}", image: :block, at: [i * step, 40] }
      fade :black, 0
      game_loop {}
    end

    assert_equal [:warning], findings(game).map(&:severity)
  end

  def test_allow_crowded_rows_on_a_painted_screen_is_refused
    game = proc do
      screen :bitmap, allow_crowded_rows: true
      game_loop {}
    end
    error = assert_raises(ArgumentError) { findings(game) }

    assert_match(/works only with `screen :tiled`/, error.message)
  end

  private def title = VBlank::Console.described(console).title

  private def piece_step = 7

  private def compiled(game) = crowd_game(console, &game)

  # The rows of +game+ past the console's count, lost pixels or not.
  private def crowded_in(game) = VBlank::IR::Backends::Reference.new.run(compiled(game), frames: 3).crowded_rows

  private def findings(game)
    evaluated = compiled_game(options: VBlank::Cartridge::Options.new(console: console), &game)
    found = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    found.findings.select { |finding| finding.check == LEFT_OUT }
  end

  private def only_finding(game)
    found = findings(game)

    assert_equal 1, found.size, found.map(&:message).join("\n")
    found.first
  end

  # A row of blocks that fit, and one more that can move away or hide after a second.
  private def row_with_a_changing_sprite(what)
    test = self
    count = blocks_that_fit
    step = block_step
    wide, tall = block_size
    moves = what == :move
    proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      count.times { |i| sprite :"block#{i}", image: :block, at: [i * step, 40] }
      last = sprite :last, image: :block, at: [count * step, 40]
      frames = 0
      if moves
        game_loop { last.y += 1 }
      else
        game_loop do
          frames += 1
          last.hide if frames > 60
        end
      end
    end
  end

  # +count+ blocks, each a sprite of its own, side by side from row 40.
  private def row_of_blocks(count, allowed: false)
    test = self
    step = block_step
    wide, tall = block_size
    proc do
      allowed ? screen(:tiled, allow_crowded_rows: true) : screen(:tiled)
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      count.times { |i| sprite :block, at: [i * step, 40] }
      game_loop {}
    end
  end

  # Two scenes with +first+ and +second+ blocks on one row, and +shared+ more outside any scene.
  private def two_scenes(first, second, shared:)
    test = self
    step = block_step
    wide, tall = block_size
    proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(wide, tall).join("\n") }
      shared.times { |i| sprite :"shared#{i}", image: :block, at: [i * step, 40] }
      state = var :state, 0
      scene :one do
        first.times { |i| sprite :"one#{i}", image: :block, at: [(shared + i) * step, 40] }
      end
      scene :two do
        second.times { |i| sprite :"two#{i}", image: :block, at: [(shared + i) * step, 40] }
      end
      game_loop do
        case state
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end
end
