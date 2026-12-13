# frozen_string_literal: true

require "test_helper"
require "pack_background_tests"

# A background from the data pack told `first_color_solid: true`: each bank's first colour is that
# bank's own colour 0, as a Game Boy Color's background palette has it, so a pixel of place 0 shows
# that colour, not the backdrop. The games are the made-up Color original of PackBackgroundGames,
# with a palette whose banks all start with a colour that is not the backdrop.
#
# The answer key is the same screen drawn by hand: each cell a picture of the game's own whose
# places are counted from 1 behind an entry nothing draws, so every pixel is a colour of its bank's
# list and none is see-through.
module PackFirstColorSolidGames
  include PackBackgroundGames

  # Eight banks of four, each starting with a colour that is not black, the backdrop.
  SOLID_PALETTE = Array.new(32) { |at| ((at * 997) + 0x0421) & 0x7FFF }.freeze
  SOLID_SCREEN = ColorScreen.new(video: COLOR_VIDEO, cells: COLOR_CELLS, palette: SOLID_PALETTE, across: COLOR_ACROSS)
  # The cell at column 3 of row 1 is told, and written by the game: tile 2 of bank 3, not turned.
  TOLD_CELL = VBlank::Original::MapCell::Cell.new(tile: 2, bank: 3)
  TOLD_AT = 7
  VBlank::Testing::InRactors.share_constants(self)

  # The screen as the original keeps it with its cell TOLD_AT drawn as the map names it, or with
  # that cell left to the game to write (as the tile 0 of bank 0, which draws only place 0).
  private def screen_with_told_cell(in_map:)
    cells = SOLID_SCREEN.cells.each_with_index.map do |cell, at|
      next cell unless at == TOLD_AT

      in_map ? [TOLD_CELL.tile, TOLD_CELL.bank] : [0, 0]
    end
    SOLID_SCREEN.with(cells: cells)
  end

  # The colours each bank shows at each step of a fade, one list a bank and a step. A list of the
  # colours the fade walks to is the game's own: `color_walk` keeps a list's first colour as it is.
  FADE_STEPS = 4
  def self.fade_colors(bank, step, black_moves: false)
    bank.map { |color| color.zero? && !black_moves ? 0 : (color + (step * 0x0421)) & 0x7FFF }
  end

  # The game loop: with +walked+ it draws the background with the lists of step N of its banks
  # (+banks+ of the palette's banks of four), one step a pass; +kept+ for lists of four, as a bank of
  # the pack is, and else of five, a colour nothing draws first, as the answer key's are.
  def self.emit_fade_loop(builder, world, palette, walked:, kept:, black_moves: false, banks: (0...(palette.length / COLOR_BANK_SIZE)).to_a)
    if walked
      emit_walked_loop(builder, world, palette, kept: kept, black_moves: black_moves, banks: banks)
    else
      emit_waiting_loop(builder)
    end
  end

  # The loop of a game that only waits.
  def self.emit_waiting_loop(builder)
    builder.instance_eval do
      game_loop { wait_vblank }
    end
  end

          bank = banks_of_four.fetch(at)
          shown = PackFirstColorSolidGames.fade_colors(bank, step, black_moves: black_moves)
  def self.emit_walked_loop(builder, world, palette, kept:, black_moves:, banks:)
    builder.instance_eval do
      banks_of_four = palette.each_slice(COLOR_BANK_SIZE).to_a
      steps = banks.to_h do |at|
        [:"palette_#{at}", (0..FADE_STEPS).map do |step|
          name = :"fade_#{at}_#{step}"
          shown = PackFirstColorSolidGames.fade_colors(banks_of_four.fetch(at), step, black_moves: black_moves)
          colors name, kept ? shown : [0, *shown]
          name
        end]
      end
      step = var :step, 0
      game_loop do
        world.draw_with(steps, showing: step)
        wait_vblank
        step.store!(step + 1)
      end
    end
  end

  # The game of the pack: the Color original's map cells and colours through the pack, told
  # +set_cells+ and written +written+ by the game before its loop, and with +walked+ every bank
  # walked up from black by its name.
  private def solid_game(from, color_screen, solid: true, set_cells: nil, written: false, walked: false, black_moves: false,
                                 sprite_behind: false, cells_in_front: false)
    cells = color_screen.cells.length
    settings = { **(solid ? { first_color_solid: true } : {}), **(cells_in_front ? { cells_in_front: true } : {}),
                 **(set_cells ? { set_cells: set_cells } : {}) }
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: color_screen.video.length
        slots.colors :palette, at: COLORS_AT, count: color_screen.palette.length
        slots.map_cells :map, count: cells
        slots.fill_from_copy do |copy, filled|
          repeat(cells) do |at|
            attributes = copy.byte(COLOR_ATTRIBUTES_AT + at)
            filled[:map].write_cell(at, tile: copy.byte(COLOR_TILE_MAP_AT + at) + (((attributes >> 3) & 1) * COLOR_BANK_TILES),
                                        bank: attributes & 7, mirrored: attributes >> 5, upside_down: attributes >> 6,
                                        in_front: (cells_in_front ? 1 : 0))
          end
        end
      end
      world = nil
      declare = -> { world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: color_screen.across, **settings }
      if sprite_behind
        # A green sprite of 8x8 at the top left, a layer behind the background that covers it.
        layers :behind, :front
        image(:marker, "#" => :green) { (["########"] * 8).join("\n") }
        layer(:behind) { sprite :marker, at: [0, 0] }
        layer(:front) { declare.call }
      elsif cells_in_front
        # Every cell is marked in front; the green sprite of 8x8 is declared after it, so it is in front of the
        # background but under its cells marked in front.
        declare.call
        image(:marker, "#" => :green) { (["########"] * 8).join("\n") }
        sprite :marker, at: [0, 0]
      else
        declare.call
      end
      world.set_cell 3, 1, TOLD_CELL if written
      PackFirstColorSolidGames.emit_fade_loop(self, world, color_screen.palette, walked: walked, kept: true, black_moves: black_moves)
    end
    b.finalize_program
    b.program
  end

  # The answer key. Every bank is a list of five, a colour nothing draws and then the bank's four,
  # each cell's places counted from 1.
  private def solid_by_hand(color_screen, walked: false)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      banks = color_screen.palette.each_slice(COLOR_BANK_SIZE).to_a
      banks.each_with_index { |bank, at| colors :"palette_#{at}", [0, *bank] }
      pictures = {}
      drawn = color_screen.cells.map do |tile, attributes|
        rows = color_screen.video.fetch(tile + (attributes[3] * COLOR_BANK_TILES)).each_slice(8).to_a
        rows = rows.map(&:reverse) if attributes[5] == 1
        rows = rows.reverse if attributes[6] == 1
        name = :"cell #{pictures.length}"
        image name, width: 8, height: 8, places: rows.flatten.map { |place| place + 1 }, colors: :"palette_#{attributes & 7}"
        pictures[name] = name
      end
      tiles :by_hand, pictures
      world = background :world, tiles: :by_hand, map: drawn.each_slice(color_screen.across).to_a
      used = color_screen.cells.map { |_, attributes| attributes & 7 }.uniq
      PackFirstColorSolidGames.emit_fade_loop(self, world, color_screen.palette, walked: walked, kept: false, banks: used)
    end
    b.finalize_program
    b.program
  end
end

# Played on each console whose backgrounds keep a bank's first colour as its own (the Color's).
module PackFirstColorSolidTests
  include PackFirstColorSolidGames

  private def map_of(program, screen, frames, player: game_player) = map_pixels(player.run(program, frames: frames).screen, screen)

  def test_place_zero_of_a_cell_shows_its_banks_first_colour
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      shown = map_of(solid_game(from, SOLID_SCREEN), SOLID_SCREEN, 3)

      assert_equal map_of(solid_by_hand(SOLID_SCREEN), SOLID_SCREEN, 3, player: VBlank::IR::Backends::Reference.new), shown
      # Cell 0 is tile 1 of bank 0, whose first pixel is place 0, and it is not the backdrop.
      refute_equal shown.first.last, shown.first.first, "the first pixel shows the bank's colour, not the backdrop"
      refute_equal map_of(solid_game(from, SOLID_SCREEN, solid: false), SOLID_SCREEN, 3), shown
    end
  end

  def test_place_zero_of_a_cell_that_draws_only_place_zero_shows_its_banks_first_colour
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      shown = map_of(solid_game(from, SOLID_SCREEN), SOLID_SCREEN, 3)

      # Cell 4 is tile 0 of bank 0: every pixel is place 0, the first of the second row's cells.
      assert_equal [shown[8][0]], (8...16).map { |y| shown[y][0] }.uniq
      refute_equal shown[8][0], shown[8].last
    end
  end

  def test_place_zero_shows_the_banks_first_colour_while_the_banks_are_walked
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      program = solid_game(from, SOLID_SCREEN, walked: true)
      by_hand = solid_by_hand(SOLID_SCREEN, walked: true)

      # The interpreter plays both on the same pass (a fresh one for each run); the run's own build of the game is held to the
      # interpreter on every pass, and shows each pass a pass later on the Color.
      [2, 4, FADE_STEPS + 2].each do |frames|
        assert_equal map_of(program_played(by_hand), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     map_of(program_played(program), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     "after #{frames} frames"
        map_of(program, SOLID_SCREEN, frames)
      end
      refute_equal map_of(program_played(program), SOLID_SCREEN, 2, player: VBlank::IR::Backends::Reference.new),
                   map_of(program_played(program), SOLID_SCREEN, 4, player: VBlank::IR::Backends::Reference.new),
                   "the fade moves the screen"
    end
  end

  def test_a_told_cell_shows_its_banks_first_colour_as_the_same_cell_in_the_map_does
    Dir.mktmpdir do |folder|
      in_map = solid_game(color_original(folder, screen_with_told_cell(in_map: true)), screen_with_told_cell(in_map: true))
      told = solid_game(color_original(folder, screen_with_told_cell(in_map: false)), screen_with_told_cell(in_map: false),
                        set_cells: [TOLD_CELL], written: true)

      assert_equal map_of(in_map, SOLID_SCREEN, 3), map_of(told, SOLID_SCREEN, 3)
    end
  end

  def test_a_told_cell_shows_its_banks_first_colour_while_the_banks_are_walked
    Dir.mktmpdir do |folder|
      in_map = solid_game(color_original(folder, screen_with_told_cell(in_map: true)), screen_with_told_cell(in_map: true), walked: true)
      told = solid_game(color_original(folder, screen_with_told_cell(in_map: false)), screen_with_told_cell(in_map: false),
                        set_cells: [TOLD_CELL], written: true, walked: true)

      [2, FADE_STEPS + 2].each do |frames|
        assert_equal map_of(in_map, SOLID_SCREEN, frames), map_of(told, SOLID_SCREEN, frames), "after #{frames} frames"
      end
    end
  end
end

# Played on each console whose background palette has no colour 0 of its own to draw: its build
# refuses the setting in words naming the console.
module PackFirstColorSolidRefusedTests
  include PackFirstColorSolidGames

  def test_first_color_solid_is_refused_naming_the_console
    Dir.mktmpdir do |folder|
      built_for_console = solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN).copy.tap { |program| program.console = game_console }
      error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
        VBlank::IR::ProgramChecks.findings_for!(built_for_console).raise_on_error!
      end

      assert_includes error.message, "first_color_solid: true"
      assert_includes error.message, VBlank::Console.described(game_console).title
    end
  end

  def test_a_background_not_told_first_color_solid_is_played_with_place_zero_showing_the_backdrop
    Dir.mktmpdir do |folder|
      shown = map_pixels(game_player.run(solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, solid: false), frames: 3).screen,
                         SOLID_SCREEN)

      # The first pixel of cell 0 is place 0: see-through, so it is the backdrop that is past the map.
      assert_equal shown.first.last, shown.first.first
    end
  end
end
