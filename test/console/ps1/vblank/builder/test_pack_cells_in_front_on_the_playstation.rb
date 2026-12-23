# frozen_string_literal: true

require "test_helper"
require "pack_cells_in_front_tests"

# Cells of a background from the data pack drawn in front of the sprites (`cells_in_front: true`),
# on every run that plays games as the PlayStation. Its chip draws whatever it is sent in the order
# it is sent, so the build draws the marked cells again, from the background's picture of its map,
# after the sprites. The shared tests are in test/pack_cells_in_front_tests.rb; the ones here hold
# what that drawing must get right on its own.
class TestPackCellsInFrontOnThePlayStation < Minitest::Test
  include PackCellsInFrontTests
  include PackCellsInFrontUnderABackgroundTests
  include PackCellsInFrontOnAPaintedScreenTests
  include PackSpritesInFrontTests
  include PackCellsInFrontFieldGames

  # A scroll that moves by part of a cell every pass, from left of the map's edge to past it, both
  # ways: PASSES_SCROLLED passes of STEP, from START. After the last the view's corner is past the
  # right and the bottom edges of a 512x512 map, partway into a cell each way.
  SCROLL_START = [-80, -60].freeze
  SCROLL_STEP = [37, 23].freeze
  PASSES_SCROLLED = 23
  # Where a map of 64x64 cells and one of 32x32 cells end.
  MAP_SIDES = [64, 32].freeze

  VBlank::Testing::InRactors.share_constants(self)

  def test_marked_cells_follow_a_scroll_round_the_edges_of_a_map_of_either_width
    Dir.mktmpdir do |folder|
      MAP_SIDES.each do |side|
        cells = field_cells(side, side)
        screen = game_player.run(scrolling_game(folder, cells, side), frames: PASSES_SCROLLED + 4).screen
        left, top = SCROLL_START.zip(SCROLL_STEP).map { |start, step| start + (step * PASSES_SCROLLED) }
        apart = pixels_apart(screen) do |x, y|
          drawn, front = map_pixel(cells, side, (x + left) % (side * 8), (y + top) % (side * 8))
          drawn && front ? drawn : SPRITE_COLOR
        end

        assert_empty apart, "a map of #{side} cells: [x, y, wanted, shown]"
      end
    end
  end

  # A cell changed to a marked tile as the game runs covers the sprite, and changed back it does
  # not.
  def test_a_cell_changed_to_a_marked_tile_and_back_hides_the_sprite_and_shows_it_again
    Dir.mktmpdir do |folder|
      program = changing_game(folder)
      { 4 => cells_written, 8 => CELLS }.each do |frames, cells|
        screen = game_player.run(program, frames: frames).screen
        wanted = wanted_pixels(cells: cells)

        assert_equal wanted, shown_pixels(screen, wanted), "after #{frames} frames"
      end
    end
  end

  # A cell changed before the background's line runs again keeps its mark, as it keeps its tile.
  def test_a_marked_cell_stays_marked_when_the_background_is_put_up_again
    Dir.mktmpdir do |folder|
      screen = game_player.run(put_up_again_game(folder), frames: 8).screen
      wanted = wanted_pixels(cells: cells_written)

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end

  # A scene's background takes the plane the scene before drew its marked cells from, and none of
  # those marks stay with it.
  def test_a_scene_taking_over_shows_its_own_marks_alone
    Dir.mktmpdir do |folder|
      program = two_scene_game(folder)
      { 3 => [CELLS, true], 7 => [FAR_CELLS, false], 11 => [CELLS, true] }.each do |frames, (cells, fronts)|
        screen = game_player.run(program, frames: frames).screen
        wanted = wanted_pixels(cells: cells, fronts: fronts)

        assert_equal wanted, shown_pixels(screen, wanted), "after #{frames} frames"
      end
    end
  end

  # Two marked backgrounds: the marked cells of the back one are over the sprites and over the
  # front one's cells not marked, and the front one's marked cells are over those.
  def test_the_marked_cells_of_two_backgrounds_keep_their_order
    Dir.mktmpdir do |folder|
      behind = CELLS
      # Cells 0 and 2 are marked on both maps with tiles that draw on both, cell 5 on the back one
      # alone, and cells 1 and 3 on the front one alone.
      before = [[2, true, 1], [2, true, 1], [1, true, 1], [3, true, 1], [1, true, 1], [3, false, 1], [3, false, 1], [2, false, 1]]
      screen = game_player.run(two_backgrounds_game(folder, behind, before), frames: 3).screen
      left, top = SPRITE_AT
      apart = pixels_apart(screen, width: 32, height: 16) do |x, y|
        back, back_front = map_pixel(behind, ACROSS, x, y)
        front, front_front = map_pixel(before, ACROSS, x, y)
        under = x.between?(left, left + SPRITE_SIDE - 1) && y.between?(top, top + SPRITE_SIDE - 1)
        next front if front && front_front
        next back if back && back_front

        under ? SPRITE_COLOR : (front || back || 0)
      end

      assert_empty apart, "[x, y, wanted, shown]"
    end
  end

  # A cell written while the game runs has its mark set where the cell is: past the first 32 columns
  # of a wide map, and on the plane of the background written, not the front one's. A marked cell
  # written over with one that is not loses its mark.
  def test_a_cell_written_past_the_first_page_and_on_the_back_background_takes_its_mark
    Dir.mktmpdir do |folder|
      screen = game_player.run(wide_writing_game(folder), frames: 6).screen
      left = WIDE_SCROLL / 8
      # The left half of tile 3, whose colour is not the sprite's.
      drawn = BANKS.fetch(0).fetch(PLACES.fetch(3).first)
      at = ->((column, row), view_left) { screen.pixel(((column - view_left) * 8) + 1, (row * 8) + 4) }

      [[BACK_WRITTEN, left], [FRONT_WRITTEN, 0]].each do |cell, view_left|
        assert_equal drawn, at.call(cell, view_left), "the cell at #{cell} is over the sprite"
      end
      assert_equal SPRITE_COLOR, at.call(BACK_UNMARKED, left), "the cell at #{BACK_UNMARKED} is behind it again"
    end
  end

  # Marked cells stop at a status bar's top, partway down a cell, whether the bar covers sprites or
  # lets them through.
  def test_marked_cells_stop_at_the_top_of_a_status_bar
    Dir.mktmpdir do |folder|
      cells = field_cells(32, 32)
      bar_color = VBlank::Graphics::Color.resolve(:blue)
      [true, false].each do |covering|
        screen = game_player.run(bar_game(folder, cells, covering: covering), frames: 4).screen
        apart = pixels_apart(screen) do |x, y|
          drawn, front = map_pixel(cells, 32, x % 256, y % 256)
          next(drawn && front ? drawn : SPRITE_COLOR) if y < BAR_TOP_ROW
          next SPRITE_COLOR unless covering

          x < 256 && y < BAR_TOP_ROW + 8 ? bar_color : 0
        end

        assert_empty apart, "a bar that #{covering ? 'covers' : 'does not cover'} sprites: [x, y, wanted, shown]"
      end
    end
  end

  # A background that hides the whole of a marked one, the drawing starting from it, still has the
  # marked cells behind it drawn over it (Reference#paint_cells_in_front).
  def test_marked_cells_of_a_hidden_background_are_drawn_over_the_one_that_hides_it
    Dir.mktmpdir do |folder|
      cells = field_cells(32, 32)
      screen = game_player.run(walled_game(folder, cells), frames: 3).screen
      wall = VBlank::Graphics::Color.resolve(:red)
      apart = pixels_apart(screen) do |x, y|
        drawn, front = map_pixel(cells, 32, x % 256, y % 256)
        drawn && front ? drawn : wall
      end

      assert_empty apart, "[x, y, wanted, shown]"
    end
  end

  # A fade by steps of a channel (`fade ..., by:`, `back_by:`) reaches the marked cells through the
  # colour tables their plane is drawn with; every pixel of each pass is held to the interpreter's
  # by the run's check.
  def test_marked_cells_follow_a_fade_by_steps
    Dir.mktmpdir do |folder|
      cells = field_cells(32, 32)
      x, y = marked_spot(cells, 32)
      shown = map_pixel(cells, 32, x, y).first
      faded = game_player.run(stepped_fade_game(folder, cells), frames: 4).screen
      returned = game_player.run(stepped_fade_game(folder, cells), frames: 12).screen

      refute_includes [shown, SPRITE_COLOR], faded.pixel(x, y), "the marked cell has moved toward white"
      assert_equal shown, returned.pixel(x, y), "the marked cell is back"
    end
  end

  # The same change with the cell to write kept in a variable, so which tile it is, and whether it
  # is marked, is known only as the game runs.
  def test_a_cell_the_game_works_out_takes_its_mark_with_it
    Dir.mktmpdir do |folder|
      game = picking_game(folder)
      x, y = WRITTEN_AT % ACROSS * 8, WRITTEN_AT / ACROSS * 8
      over = ->(frames) { game_player.run(game, frames: frames).screen }
      marked = (0...64).filter_map do |at|
        spot = [x + (at % 8), y + (at / 8)]
        spot if PLACES.fetch(WRITTEN.first).fetch(at).positive?
      end.find { |px, py| px.between?(SPRITE_AT[0], SPRITE_AT[0] + SPRITE_SIDE - 1) && py >= SPRITE_AT[1] }

      refute_nil marked, "the written cell is over the sprite"
      refute_equal SPRITE_COLOR, over.call(4).pixel(*marked), "marked: over the sprite"
      assert_equal SPRITE_COLOR, over.call(8).pixel(*marked), "written back unmarked: under it"
    end
  end

  # A sprite in front is over all the screen holds, drawn after it: over a status bar that covers
  # the other sprites, and over a background of a layer that is in front of them
  # (Reference#paint_sprites_in_front).
  def test_a_sprite_in_front_is_over_a_covering_bar_and_over_a_layer_in_front_of_the_others
    Dir.mktmpdir do |folder|
      cells = field_cells(32, 32)
      front = VBlank::Graphics::Color.resolve(:white)
      [:bar, :layer].each do |over|
        screen = game_player.run(front_sprite_game(folder, cells, over: over), frames: 4).screen
        apart = pixels_apart(screen, width: 32, height: 32) { front }

        assert_empty apart.map { |x, y, _, shown| [x, y, shown] }, "over a #{over}: [x, y, shown]"
      end
    end
  end

  # Over a painted screen there are no cells to be in front of: a sprite in front is drawn over
  # the other sprites there, though it was declared first.
  def test_a_sprite_in_front_over_a_painted_screen_is_over_the_other_sprites
    screen = game_player.run(painted_front_game, frames: 3).screen
    white, green, blue = %i[white green blue].map { |name| VBlank::Graphics::Color.resolve(name) }

    assert_equal white, screen.pixel(35, 35), "where the two sprites overlap"
    assert_equal green, screen.pixel(24, 24), "the other sprite alone"
    assert_equal blue, screen.pixel(200, 200), "the painting"
  end

  # A marked background in a see-through layer mixes its marked cells with the sprite under them,
  # and one with its colours walked by a tint tints them with everything else: every pixel of each
  # pass is held to the interpreter's by the run's check.
  def test_marked_cells_mix_with_a_see_through_layer_and_follow_a_tint
    Dir.mktmpdir do |folder|
      cells = field_cells(32, 32)
      see_through = game_player.run(mixed_game(folder, cells), frames: 3).screen
      tinted = game_player.run(tinted_game(folder, cells), frames: 6).screen
      x, y = marked_spot(cells, 32)

      refute_equal SPRITE_COLOR, see_through.pixel(x, y), "the marked cell mixes over the sprite"
      refute_includes [SPRITE_COLOR, map_pixel(cells, 32, x, y).first], tinted.pixel(x, y), "the marked cell is tinted"
    end
  end

  # The first pixel of the map that a marked cell draws.
  private def marked_spot(cells, across)
    (0...(across * 8)).each do |x|
      drawn, front = map_pixel(cells, across, x, 0)
      return [x, 0] if drawn && front
    end
  end

  private def scrolling_game(folder, cells, side)
    start_x, start_y = SCROLL_START
    step_x, step_y = SCROLL_STEP
    field_game(folder, [cells]) do |pack|
      world = background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: side,
                                 cells_in_front: true
      PackCellsInFrontFieldGames.cover_screen(self)
      passes = var :passes, 0
      game_loop do
        passes += 1 if passes < PASSES_SCROLLED
        world.scroll_to start_x + (passes * step_x), start_y + (passes * step_y)
        wait_vblank
      end
    end
  end

  private def bar_game(folder, cells, covering:)
    field_game(folder, [cells]) do |pack|
      image(:strip, "#" => :blue) { "########\n" * 8 }
      tiles :bar_tiles, "#" => :strip
      background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                         cells_in_front: true
      PackCellsInFrontFieldGames.cover_screen(self)
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32], top: BAR_TOP_ROW
      bar.covers_sprites = true if covering
      game_loop { wait_vblank }
    end
  end

  private def walled_game(folder, cells)
    field_game(folder, [cells]) do |pack|
      image(:brick, "#" => :red) { "########\n" * 8 }
      tiles :walls, "#" => :brick
      background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                         cells_in_front: true
      background :wall, tiles: :walls, map: Array.new(32) { "#" * 32 }
      game_loop { wait_vblank }
    end
  end

  private def painted_front_game
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :blue
      image(:cursor, "#" => :white) { Array.new(16, "#" * 16).join("\n") }
      image(:other, "#" => :green) { Array.new(16, "#" * 16).join("\n") }
      sprite :cursor, at: [30, 30], over_picture: true, in_front: true
      sprite :other, at: [20, 20], over_picture: true
      game_loop { wait_vblank }
    end
    builder.finalize_program
    builder.program
  end

  # A sprite in front at the screen's corner, under a status bar from the top row that covers the
  # other sprites, or under a layer in front of the other sprites.
  private def front_sprite_game(folder, cells, over:)
    field_game(folder, [cells]) do |pack|
      image(:brick, "#" => :blue) { "########\n" * 8 }
      image(:cursor, "#" => :white) { Array.new(32, "#" * 32).join("\n") }
      tiles :walls, "#" => :brick
      layers :low, :high if over == :layer
      world = lambda do
        background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                           cells_in_front: true
      end
      if over == :layer
        layer(:low) { world.call }
        layer(:high) { background :wall, tiles: :walls, map: Array.new(32) { "#" * 32 } }
      else
        world.call
        status_bar(:score, tiles: :walls, map: ["#" * 32] * 4, top: 0).covers_sprites = true
      end
      sprite :cursor, at: [0, 0], in_front: true
      game_loop { wait_vblank }
    end
  end

  # White by six steps of a channel more on each of the first four passes, then back.
  private def stepped_fade_game(folder, cells)
    field_game(folder, [cells]) do |pack|
      background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                         cells_in_front: true
      PackCellsInFrontFieldGames.cover_screen(self)
      passes = var :passes, 0
      game_loop do
        passes += 1 if passes < 8
        if passes <= 4
          fade :white, by: passes * 6
        else
          fade :white, back_by: (passes - 4) * 8
        end
        wait_vblank
      end
    end
  end

  private def mixed_game(folder, cells)
    field_game(folder, [cells]) do |pack|
      image(:floor, "#" => :red) { "########\n" * 8 }
      tiles :over, "#" => :floor
      layers :floor, :glass
      layer(:floor) { background :floor, tiles: :over, map: Array.new(32) { "#" * 32 } }
      layer(:glass, transparency: 50) do
        background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                           cells_in_front: true
      end
      PackCellsInFrontFieldGames.cover_screen(self)
      game_loop { wait_vblank }
    end
  end

  private def tinted_game(folder, cells)
    field_game(folder, [cells]) do |pack|
      background :world, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                         cells_in_front: true
      PackCellsInFrontFieldGames.cover_screen(self)
      amount = var :amount, 0
      game_loop do
        amount += 10 if amount < 40
        tint :red, amount
        wait_vblank
      end
    end
  end

  # The original's two rows of cells, told a marked tile and the tile behind that it replaces,
  # written on the second pass and written back on the fifth.
  private def changing_game(folder)
    marked, behind = [WRITTEN, CELLS.fetch(WRITTEN_AT)].map { |tile, front| GENESIS_FRONT_CELL.(tile, front) }
    field_game(folder, [CELLS]) do |pack|
      machine = background :machine, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: ACROSS,
                                     cells_in_front: true, set_cells: [marked, behind]
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      passes = var :passes, 0
      game_loop do
        passes += 1
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, marked if passes == 2
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, behind if passes == 5
        wait_vblank
      end
    end
  end

  private def picking_game(folder)
    marked, behind = [WRITTEN, CELLS.fetch(WRITTEN_AT)].map { |tile, front| GENESIS_FRONT_CELL.(tile, front) }
    field_game(folder, [CELLS]) do |pack|
      machine = background :machine, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: ACROSS,
                                     cells_in_front: true, set_cells: [marked, behind]
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      passes = var :passes, 0
      written = var :written, marked
      game_loop do
        passes += 1
        written = behind if passes == 5
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, written if passes == 2 || passes == 5
        wait_vblank
      end
    end
  end

  # The background's line in a routine the game calls on every pass, its cell written once, on the
  # second.
  private def put_up_again_game(folder)
    marked = GENESIS_FRONT_CELL.(*WRITTEN)
    field_game(folder, [CELLS]) do |pack|
      passes = var :passes, 0
      func(:show_machine) do
        machine = background :machine, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: ACROSS,
                                       cells_in_front: true, set_cells: [marked]
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, marked if passes == 2
      end
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      game_loop do
        passes += 1
        call :show_machine
        wait_vblank
      end
    end
  end

  # A scene with the original's cells marked in front, then one with the other marks and none read,
  # and then the first again: its background goes up on the plane the first's went up on.
  private def two_scene_game(folder)
    field_game(folder, [CELLS, FAR_CELLS]) do |pack|
      scene(:first) do
        background :first_room, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: ACROSS,
                                cells_in_front: true
      end
      scene(:second) do
        background :second_room, tiles: pack[:video], map: pack[:map1], colors: pack[:palette], across: ACROSS
      end
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      passes = var :passes, 0
      stage = var :stage, 0
      game_loop do
        passes += 1
        stage = 1 if passes == 4
        stage = 0 if passes == 8
        case stage
        when 0 then call :first
        when 1 then call :second
        end
        wait_vblank
      end
    end
  end

  private def two_backgrounds_game(folder, behind, before)
    field_game(folder, [behind, before]) do |pack|
      background :behind, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: ACROSS,
                          cells_in_front: true
      background :before, tiles: pack[:video], map: pack[:map1], colors: pack[:palette], across: ACROSS,
                          cells_in_front: true
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      game_loop { wait_vblank }
    end
  end

  # Two backgrounds of maps that draw nothing but one marked cell of the back one, the back one's
  # view WIDE_SCROLL along its 64 columns. On the second pass a marked cell is written on each, and
  # the back one's marked cell is written over with one that is not marked.
  private def wide_writing_game(folder)
    empty = Array.new(64 * 32) { [0, false] }
    back = empty.dup.tap { |cells| cells[(BACK_UNMARKED[1] * 64) + BACK_UNMARKED[0]] = [3, true] }
    marked, unmarked = [true, false].map { |front| GENESIS_FRONT_CELL.(3, front) }
    field_game(folder, [back, empty]) do |pack|
      back_one = background :back, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 64,
                                   cells_in_front: true, set_cells: [marked, unmarked]
      front_one = background :front, tiles: pack[:video], map: pack[:map1], colors: pack[:palette], across: 64,
                                     cells_in_front: true, set_cells: [marked]
      PackCellsInFrontFieldGames.cover_screen(self)
      passes = var :passes, 0
      game_loop do
        passes += 1
        back_one.scroll_to WIDE_SCROLL, 0
        if passes == 2
          back_one.set_cell(*BACK_WRITTEN, marked)
          back_one.set_cell(*BACK_UNMARKED, unmarked)
          front_one.set_cell(*FRONT_WRITTEN, marked)
        end
        wait_vblank
      end
    end
  end

  # How far along its map the back background of #wide_writing_game shows, and the cells, as
  # [column, row], that game writes: two past the map's first 32 columns on the back background,
  # one on the front one.
  WIDE_SCROLL = 160
  BACK_WRITTEN = [40, 5].freeze
  BACK_UNMARKED = [44, 9].freeze
  FRONT_WRITTEN = [20, 14].freeze
  # The row the status bar's top is at, partway down a row of cells.
  BAR_TOP_ROW = 100
end
