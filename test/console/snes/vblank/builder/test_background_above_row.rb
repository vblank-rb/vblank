# frozen_string_literal: true

require "test_helper"
require "background_above_row_tests"

# A background held above a row of the screen. A bar in the top rows slides inside them, and what is
# under them stays still and is never covered. Each row of the bar is a colour of its own, so a pixel
# says how far it has slid.
class TestBackgroundAboveRow < Minitest::Test
  include BackgroundAboveRowTests

  private def sliding
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:top_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:low_tile, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "t" => :top_tile, "l" => :low_tile
      layers :under, :over
      layer(:under) { background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 } }
      layer :over do
        bar = background :bar, tiles: :bar_set, map: Array.new(4) { "t" * 32 } + Array.new(4) { "l" * 32 }, above_row: ROWS
        slid = var :slid, 0
        changes = var :changes, 0
        game_loop do
          changes += 1
          slid += 4 if held(:a) && slid < 32
          bar.scroll_to 0, slid
          bar.set_tile 0, 0, "l" if changes == 6
        end
      end
    end
    b.finalize_program
    b.program
  end

  # The bar scrolled once, on the third pass, to its blue rows, and never again.
  private def scrolled_once(beside_two: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:top_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:low_tile, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "t" => :top_tile, "l" => :low_tile
      background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 }
      background :walls, tiles: :field_set, map: Array.new(32) { "#" * 32 } if beside_two
      bar = background :bar, tiles: :bar_set, map: Array.new(32) { |row| (row / 4 == 1 ? "l" : "t") * 32 },
                             above_row: ROWS
      passes = var :passes, 0
      game_loop do
        passes += 1
        bar.scroll_to 0, ROWS if passes == 3
      end
    end
    b.finalize_program
    b.program
  end

  # The same bar declared in a scene the game loop calls on every pass. With +top_scroll+, the
  # scene's top gives it scroll 0 as well, outside any test.
  private def scrolled_once_in_scene(top_scroll: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:top_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:low_tile, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "t" => :top_tile, "l" => :low_tile
      var :state, 0
      passes = var :passes, 0
      scene(:stage) do
        background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 }
        bar = background :bar, tiles: :bar_set, map: Array.new(32) { |row| (row / 4 == 1 ? "l" : "t") * 32 },
                               above_row: ROWS
        bar.scroll_to 0, 0 if top_scroll
        bar.scroll_to 0, ROWS if passes == 3
      end
      game_loop do
        passes += 1
        call({ 0 => :stage }, number: :state)
      end
    end
    b.finalize_program
    b.program
  end

  # Nine passes after the one scroll: the bar's blue rows above its row, the field under it.
  private def assert_scroll_held(program)
    screen = game_player.run(program, frames: 12).screen

    assert_equal BLUE, screen.pixel(100, 0)
    assert_equal BLUE, screen.pixel(100, ROWS - 1)
    assert_equal GREEN, screen.pixel(100, ROWS)
  end

  # A scroll given on one pass holds on the passes after, as a plain background's does: on the
  # first two layers, on the third beside two others, and in a scene. A line at a scene's top that
  # gives a scroll runs on every pass the scene is up, and puts the bar back there each pass.
  def test_a_scroll_given_once_holds_on_the_passes_after
    assert_scroll_held(scrolled_once)
  end

  def test_a_scroll_given_once_holds_beside_two_backgrounds
    assert_scroll_held(scrolled_once(beside_two: true))
  end

  def test_a_scroll_given_once_holds_in_a_scene
    assert_scroll_held(scrolled_once_in_scene)
  end

  def test_a_scroll_at_the_scene_s_top_is_given_again_on_every_pass
    program = scrolled_once_in_scene(top_scroll: true)

    assert_equal BLUE, game_player.run(program, frames: 3).screen.pixel(100, 0), "the pass that scrolls"
    assert_equal RED, game_player.run(program, frames: 12).screen.pixel(100, 0), "the passes after"
  end

  # Only the first scene holds one, so the second has both layers on every row again.
  private def two_scenes
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:top_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "t" => :top_tile
      state = var :state, 0
      passes = var :passes, 0
      scene(:held) do
        background :full, tiles: :bar_set, map: Array.new(8) { "t" * 32 }, above_row: ROWS
      end
      scene(:plain) do
        background :free, tiles: :bar_set, map: Array.new(8) { "t" * 32 }
      end
      game_loop do
        passes += 1
        state = 1 if passes == 6
        call({ 0 => :held, 1 => :plain }, number: :state)
      end
    end
    b.finalize_program
    b.program
  end

  # A stage laid out as a Super Nintendo game lays one out: a bar held above row 32, over an arena of
  # two backgrounds, a floor and walls see-through in places, each scrolled its own way. The bar is
  # of two colours and covers its rows; the walls' steps show the floor's stripes through them.
  STAGE_ROWS = 32
  STRIPES = (0...8).map { |row| (0...8).map { |col| (col * 3) + row < 9 ? "#" : "." }.join }.freeze
  STEPS = (0...8).map { |row| (0...8).map { |col| col > row ? "#" : "." }.join }.freeze
  WALLS_SCROLL = [8, -25].freeze
  WHITE = 0x7FFF
  YELLOW = 0x03FF
  BLACK = 0x0000 # The backdrop, which no screen here sets

  # A red square that climbs a pixel a pass from row CROSSING_START across the bar's row.
  CROSSING_X = 100
  CROSSING_SIDE = 16
  CROSSING_START = 40
  # The frames the crossing test plays, and the rows the square covers then, a pass either way,
  # above the bar's row and from it down.
  CROSSING_FRAMES = 20
  CROSSING_ROWS_ABOVE = ((CROSSING_START - CROSSING_FRAMES + 2)...STAGE_ROWS).freeze
  CROSSING_ROWS_BELOW = (STAGE_ROWS...(CROSSING_START - CROSSING_FRAMES - 1 + CROSSING_SIDE)).freeze

  # The stage in blocks of +size+. With +alone+ the bar is shown alone above its row
  # (`alone: true` or `:without_sprites`), its steps' other half see-through and its first row of
  # cells empty. With +crossing+ a sprite climbs across the bar's row (CROSSING_X).
  private def stage(size = 1, alone: false, crossing: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      if crossing
        image(:crossing, "#" => :red) { Array.new(CROSSING_SIDE) { "#" * CROSSING_SIDE }.join("\n") }
        climb = var :climb, 0
        square = sprite :crossing, at: [CROSSING_X, CROSSING_START]
      end
      image(:floor_art, "#" => :red, "." => :blue) { STRIPES.join("\n") }
      image(:wall_art, "#" => :green, "." => :transparent) { STEPS.join("\n") }
      image(:bar_art, "#" => :white, "." => alone ? :transparent : :yellow) { STEPS.join("\n") }
      tiles :floor_tiles, "a" => :floor_art
      tiles :wall_tiles, "a" => :wall_art
      tiles :bar_tiles, "a" => :bar_art
      background(:floor, tiles: :floor_tiles, map: Array.new(32) { "a" * 32 }).scroll_to 0, 0
      background(:walls, tiles: :wall_tiles, map: Array.new(32) { "a" * 32 }).scroll_to(*WALLS_SCROLL)
      bar_map = Array.new(4) { |row| (alone && row.zero? ? " " : "a") * 32 }
      background :bar, tiles: :bar_tiles, map: bar_map, above_row: STAGE_ROWS, alone: alone
      game_loop do
        pixelate size, sprites: false
        if crossing
          climb += 1
          square.move_to CROSSING_X, CROSSING_START - climb
        end
      end
    end
    b.finalize_program
    b.program
  end

  # What a player sees at (+x+, +y+) of the stage as drawn: the bar above its row, and below it the
  # walls where their steps are drawn and the floor through the rest, each at its own scroll.
  private def stage_pixel(x, y)
    return STEPS[y % 8][x % 8] == "#" ? WHITE : YELLOW if y < STAGE_ROWS

    arena_pixel(x, y)
  end

  # The arena alone at (+x+, +y+): the walls, and the floor through them.
  private def arena_pixel(x, y)
    across, down = WALLS_SCROLL
    return GREEN if STEPS[(y + down) % 8][(x + across) % 8] == "#"

    STRIPES[y % 8][x % 8] == "#" ? RED : BLUE
  end

  def test_a_bar_above_its_row_over_two_backgrounds_each_at_its_own_scroll
    screen = game_player.run(stage, frames: 4).screen
    spots = (0...240).step(3).flat_map { |x| (0...200).step(2).map { |y| [x, y] } }

    spots.each { |x, y| assert_equal stage_pixel(x, y), screen.pixel(x, y), "(#{x}, #{y})" }
  end

  # In blocks of 6, each layer in blocks at its own scroll: a block shows the pixel at its top left.
  # The block that straddles the row, rows 30 to 35, is the bar's on its rows above the row and,
  # from the row down, the arena as the block's first row reads it, since the console's count of a
  # block's lines runs on through the split.
  def test_a_bar_above_its_row_over_two_backgrounds_in_blocks
    screen = game_player.run(stage(6), frames: 4).screen
    spots = (0...240).step(5).flat_map { |x| (0...200).map { |y| [x, y] } }

    spots.each do |x, y|
      left = x - (x % 6)
      top = y - (y % 6)
      expected = y >= STAGE_ROWS && top < STAGE_ROWS ? arena_pixel(left, top) : stage_pixel(left, top)
      assert_equal expected, screen.pixel(x, y), "(#{x}, #{y})"
    end
  end

  # The same in blocks of 6 with the bar shown alone: above the row a block shows the bar alone at
  # its top left, the backdrop through its see-through pixels and its empty first row of cells.
  def test_a_bar_shown_alone_over_two_backgrounds_in_blocks
    screen = game_player.run(stage(6, alone: true), frames: 4).screen
    spots = (0...240).step(5).flat_map { |x| (0...200).map { |y| [x, y] } }

    spots.each do |x, y|
      left = x - (x % 6)
      top = y - (y % 6)
      expected = if y >= STAGE_ROWS then arena_pixel(left, top)
                 elsif top >= 8 && STEPS[top % 8][left % 8] == "#" then WHITE
                 else BLACK
                 end
      assert_equal expected, screen.pixel(x, y), "(#{x}, #{y})"
    end
  end

  # Shown alone without sprites (`alone: :without_sprites`), on the third layer beside two
  # backgrounds: a sprite climbing across the row is hidden above it, where the bar and the backdrop
  # show, and shown from the row down. With `alone: true` it shows above the row too.
  def test_a_bar_shown_alone_without_sprites_over_two_backgrounds_hides_a_sprite_above_its_row
    { without_sprites: false, true => true }.each do |alone, sprite_above|
      screen = game_player.run(stage(alone: alone, crossing: true), frames: CROSSING_FRAMES).screen

      (CROSSING_X...(CROSSING_X + CROSSING_SIDE)).each do |x|
        CROSSING_ROWS_ABOVE.each do |y|
          expected = if sprite_above then RED
                     else STEPS[y % 8][x % 8] == "#" ? WHITE : BLACK
                     end
          assert_equal expected, screen.pixel(x, y), "alone: #{alone.inspect} above the row at (#{x}, #{y})"
        end
        CROSSING_ROWS_BELOW.each { |y| assert_equal RED, screen.pixel(x, y), "alone: #{alone.inspect} below the row at (#{x}, #{y})" }
      end
    end
  end

  # Shown alone (`alone: true`), the bar's see-through pixels and its empty cells show the backdrop
  # above its row, and the arena of two backgrounds shows from the row down as before.
  def test_a_bar_shown_alone_over_two_backgrounds_shows_the_backdrop_through_it
    screen = game_player.run(stage(alone: true), frames: 4).screen
    spots = (0...240).step(3).flat_map { |x| (0...200).step(2).map { |y| [x, y] } }

    spots.each do |x, y|
      expected = if y >= STAGE_ROWS then arena_pixel(x, y)
                 elsif y >= 8 && STEPS[y % 8][x % 8] == "#" then WHITE
                 else BLACK
                 end
      assert_equal expected, screen.pixel(x, y), "(#{x}, #{y})"
    end
  end

  def test_a_background_shows_only_above_its_row
    run = game_player.run(sliding, frames: 8)

    assert_equal RED, run.screen.pixel(100, ROWS - 1)
    refute_equal RED, run.screen.pixel(100, ROWS)
    assert_equal GREEN, run.screen.pixel(100, ROWS)
  end

  def test_it_scrolls_inside_its_rows_and_the_rows_under_them_stay
    run = game_player.hold(:a).run(sliding, frames: 16)

    assert_equal BLUE, run.screen.pixel(100, 0)
    assert_equal BLUE, run.screen.pixel(100, ROWS - 1)
    assert_equal GREEN, run.screen.pixel(100, ROWS)
  end

  def test_a_cell_changed_shows_inside_its_rows
    run = game_player.run(sliding, frames: 10)

    assert_equal BLUE, run.screen.pixel(4, 4)
  end

  def test_a_scene_after_it_has_the_whole_screen
    run = game_player.run(two_scenes, frames: 16)

    assert_equal RED, run.screen.pixel(100, ROWS + 4)
  end

  # Two bars shown alone above a row on one screen, the second in a scene that adds it to the bar
  # every screen shows: neither the interpreter nor a console's build picks one.
  private def two_alone_bars
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:top_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :bar_set, "t" => :top_tile
      background :score, tiles: :bar_set, map: Array.new(4) { "t" * 32 }, above_row: ROWS, alone: :without_sprites
      var :state, 0
      scene(:stage) { background :lives, tiles: :bar_set, map: Array.new(2) { "t" * 32 }, above_row: 16, alone: true }
      game_loop { call({ 0 => :stage }, number: :state) }
    end
    b.finalize_program
    b.program
  end

  def test_two_bars_shown_alone_on_one_screen_are_refused
    error = assert_raises(VBlank::IR::ProgramError, VBlank::IR::Guardrails::ValidationError) do
      game_player.run(two_alone_bars, frames: 2)
    end

    assert_match(/:score and :lives alone above a row/, error.message)
  end

  # A scene with an alone bar, then one without, over a field every screen shows: the second scene's
  # bar is not alone, so the field shows through its see-through pixels above the row; the third has
  # no bar, so the field covers every row. +after+ is :plain_bar or :no_bar.
  private def alone_bar_followed_by(after)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:bar_art, "#" => :white, "." => :transparent) { STEPS.join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "a" => :bar_art
      state = var :state, 0
      passes = var :passes, 0
      background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 }
      scene(:held) { background :alone_bar, tiles: :bar_set, map: Array.new(4) { "a" * 32 }, above_row: ROWS, alone: true }
      if after == :plain_bar
        scene(:plain_bar) { background :plain_bar, tiles: :bar_set, map: Array.new(4) { "a" * 32 }, above_row: ROWS }
      else
        scene(:no_bar) { nil }
      end
      game_loop do
        passes += 1
        state = 1 if passes == 6
        call({ 0 => :held, 1 => after }, number: :state)
      end
    end
    b.finalize_program
    b.program
  end

  # A see-through pixel of the bar's first tile, row 1 of the bar (STEPS: "." where the column is
  # not past the row).
  SEE_THROUGH_SPOT = [1, 1].freeze

  def test_a_scene_after_an_alone_bar_shows_the_field_through_a_bar_that_is_not_alone
    x, y = SEE_THROUGH_SPOT
    assert_equal BLACK, game_player.run(alone_bar_followed_by(:plain_bar), frames: 4).screen.pixel(x, y), "alone"
    assert_equal GREEN, game_player.run(alone_bar_followed_by(:plain_bar), frames: 16).screen.pixel(x, y), "not alone"
  end

  def test_a_scene_with_no_bar_after_an_alone_bar_shows_the_field_on_every_row
    x, y = SEE_THROUGH_SPOT
    screen = game_player.run(alone_bar_followed_by(:no_bar), frames: 16).screen

    assert_equal GREEN, screen.pixel(x, y)
    assert_equal GREEN, screen.pixel(100, 4)
  end

  # A scene with an alone bar over a field every screen shows, and a scene the game never picks
  # holding a bar of its own above a lower row. That bar's line never runs, so it is on no screen:
  # the field shows on the rows between the two rows, and the build has room for both scenes.
  NEVER_ROWS = 48

  private def alone_bar_beside_scene_never_picked
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:bar_art, "#" => :white, "." => :transparent) { STEPS.join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :bar_set, "a" => :bar_art
      var :state, 0
      background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 }
      scene(:held) { background :alone_bar, tiles: :bar_set, map: Array.new(4) { "a" * 32 }, above_row: ROWS, alone: true }
      scene(:never) { background :never_bar, tiles: :bar_set, map: Array.new(8) { "a" * 32 }, above_row: NEVER_ROWS }
      game_loop { call({ 0 => :held }, number: :state) }
    end
    b.finalize_program
    b.program
  end

  def test_a_bar_in_a_scene_never_picked_leaves_room_for_an_alone_bar
    screen = game_player.run(alone_bar_beside_scene_never_picked, frames: 4).screen

    assert_equal WHITE, screen.pixel(5, 1), "the alone bar"
    assert_equal BLACK, screen.pixel(1, 1), "the backdrop through the alone bar"
    assert_equal GREEN, screen.pixel(5, ROWS + 4), "the field, where the bar never picked would be"
  end

  # A field held to a box that slides right a pixel a pass and crosses an alone bar's row, beside
  # that bar. The box and the bar each take a part of the display of their own, so both work: the
  # box is a window that masks the field's layer (fullsnes, W12SEL and TMW), and the bar's row is a
  # line table that changes which layers the main screen shows (TM). The field shows only inside
  # the box and only from the bar's row down. With +walls+, a red background every
  # screen shows behind the field, so the bar goes on the third layer.
  BOX = [8, 16, 64, 48].freeze

  private def boxed_field_beside_alone_bar(walls: false)
    left, top, width, height = BOX
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:field_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:wall_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:bar_art, "#" => :white, "." => :transparent) { STEPS.join("\n") }
      tiles :field_set, "#" => :field_tile
      tiles :wall_set, "#" => :wall_tile
      tiles :bar_set, "a" => :bar_art
      background :walls, tiles: :wall_set, map: Array.new(32) { "#" * 32 } if walls
      field = background :field, tiles: :field_set, map: Array.new(32) { "#" * 32 }
      background :bar, tiles: :bar_set, map: Array.new(4) { "a" * 32 }, above_row: ROWS, alone: true
      passes = var :passes, 0
      game_loop do
        passes += 1
        field.show_only_inside left + passes, top, width, height
      end
    end
    b.finalize_program
    b.program
  end

  # A column inside the box on every pass played, and one left of it on every pass.
  IN_BOX_X = 28
  LEFT_OF_BOX_X = 8

  def test_a_field_held_to_a_box_beside_an_alone_bar
    [false, true].each do |walls|
      screen = game_player.run(boxed_field_beside_alone_bar(walls: walls), frames: 8).screen
      behind = walls ? RED : BLACK
      in_box_above_row = BOX[1] + 1

      assert_equal WHITE, screen.pixel(5, 1), "walls: #{walls}, the bar"
      assert_equal BLACK, screen.pixel(1, 1), "walls: #{walls}, the backdrop through the bar"
      assert_equal STEPS[in_box_above_row % 8][IN_BOX_X % 8] == "#" ? WHITE : BLACK, screen.pixel(IN_BOX_X, in_box_above_row),
                   "walls: #{walls}, in the box above the row, the bar alone"
      assert_equal GREEN, screen.pixel(IN_BOX_X, ROWS + 1), "walls: #{walls}, in the box below the row"
      assert_equal behind, screen.pixel(LEFT_OF_BOX_X, ROWS + 1), "walls: #{walls}, left of the box"
      assert_equal behind, screen.pixel(IN_BOX_X, BOX[1] + BOX[3] + 1), "walls: #{walls}, under the box"
    end
  end
end
