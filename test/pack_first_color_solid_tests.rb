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

  # Eight banks of four, each starting with a colour that is not black, the backdrop, on any
  # console: every first colour keeps some of its brightness with three bits a channel (Genesis).
  SOLID_PALETTE = Array.new(32) { |at| ((at * 997) + 0x1CE7) & 0x7FFF }.freeze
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

  # The pictures each of the two tiles that take turns goes through, tiles of the original's video:
  # tile 0 is all place 0 and tile 1 has all four places.
  BELT = { 1 => [0, 1, 2, 3], 2 => [1, 0, 3, 2] }.freeze
  BELT_LENGTH = 4

  # +screen+ as it looks while each tile of BELT shows its picture number +picture+.
  private def screen_showing(screen, picture)
    video = screen.video.dup
    BELT.each { |tile, pictures| video[tile] = screen.video.fetch(pictures.fetch(picture)) }
    screen.with(video: video)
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
  def self.emit_fade_loop(builder, world, palette, walked:, kept:, black_moves: false, banks: (0...(palette.length / COLOR_BANK_SIZE)).to_a,
                          belt: nil)
    if walked
      emit_walked_loop(builder, world, palette, kept: kept, black_moves: black_moves, banks: banks, belt: belt)
    else
      emit_waiting_loop(builder, belt: belt)
    end
  end

  # A status bar of pictures of the pack's tiles 0 and 1, in the first bank's list, whose colors it
  # shares with +world+. It stands on a row of every console's screen.
  BAR_TOP = 128
  def self.emit_shared_bar(builder, pack, world)
    builder.instance_eval do
      image :bar_one, width: 8, height: 8, colors: :palette_0, places: pack[:video].tile(0), first_color_solid: true
      image :bar_two, width: 8, height: 8, colors: :palette_0, places: pack[:video].tile(1), first_color_solid: true
      tiles :bar_tiles, "1" => :bar_one, "2" => :bar_two
      status_bar :score, tiles: :bar_tiles, map: ["12" * 10], top: BAR_TOP, shares_colors_with: world
    end
  end

  # A background declared after the pack's, so it is in front of it: green posts in the left half
  # of each tile of the top row, see-through in the right half.
  def self.emit_background_in_front(builder)
    builder.instance_eval do
      image :post, width: 8, height: 8, data: Array.new(8, ([:green] * 4) + ([:transparent] * 4)).flatten
      tiles :posts, "|" => :post
      background :fence, tiles: :posts, map: ["||||"]
    end
  end

  # A status bar of the same posts as #emit_background_in_front, from the second row of cells down.
  def self.emit_bar_in_front(builder)
    builder.instance_eval do
      image :post, width: 8, height: 8, data: Array.new(8, ([:green] * 4) + ([:transparent] * 4)).flatten
      tiles :posts, "|" => :post
      status_bar :score, tiles: :posts, map: ["||||"], top: 8
    end
  end

  # The loop of a game that only waits, and with +belt+ shows its next picture each pass.
  def self.emit_waiting_loop(builder, belt: nil)
    builder.instance_eval do
      step = var :step, 0
      game_loop do
        belt&.show(step % PackFirstColorSolidGames::BELT_LENGTH)
        wait_vblank
        step += 1
      end
    end
  end

  def self.emit_walked_loop(builder, world, palette, kept:, black_moves:, banks:, belt: nil)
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
        belt&.show(step % PackFirstColorSolidGames::BELT_LENGTH)
        wait_vblank
        step += 1
      end
    end
  end

  # The game of the pack: the Color original's map cells and colours through the pack, told
  # +set_cells+ and written +written+ by the game before its loop, and with +walked+ every bank
  # walked up from black by its name.
  private def solid_game(...) = solid_built(...).first

  # The program and the pack file its build made. With +turning+ the tiles of BELT take turns
  # through their pictures, one a pass.
  private def solid_built(from, color_screen, solid: true, set_cells: nil, written: false, walked: false, black_moves: false,
                                  sprite_behind: false, cells_in_front: false, sprite_on_top: false, turning: false, bar: false,
                                  background_in_front: false, bar_in_front: false, marker: true,
                                  options: VBlank::Cartridge::Options.new)
    cells = color_screen.cells.length
    settings = { **(solid ? { first_color_solid: true } : {}), **(cells_in_front ? { cells_in_front: true } : {}),
                 **(set_cells ? { set_cells: set_cells } : {}) }
    b = VBlank::Builder.new(options: options)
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
      if turning
        belt = tile_pictures :belt, tiles: PackFirstColorSolidGames::BELT.to_h { |tile, pictures|
          [pack[:video].tile(tile), pictures.map { |picture| pack[:video].tile(picture) }]
        }
      end
      world = nil
      declare = -> { world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: color_screen.across, **settings }
      if sprite_behind
        # A green sprite of 8x8 at the top left, a layer behind the background that covers it.
        layers :behind, :front
        image(:marker, "#" => :green) { (["########"] * 8).join("\n") }
        layer(:behind) { sprite :marker, at: [0, 0] }
        layer(:front) { declare.call }
      elsif (cells_in_front && !background_in_front && marker) || sprite_on_top
        # The green sprite of 8x8 is declared after the background, so it is in front of it. With
        # +cells_in_front+ every cell is marked in front, and the sprite is under them, but not with
        # +background_in_front+, or +marker+ false, whose games have no sprite.
        declare.call
        image(:marker, "#" => :green) { (["########"] * 8).join("\n") }
        sprite :marker, at: [0, 0]
      else
        declare.call
      end
      PackFirstColorSolidGames.emit_background_in_front(self) if background_in_front
      PackFirstColorSolidGames.emit_bar_in_front(self) if bar_in_front
      PackFirstColorSolidGames.emit_shared_bar(self, pack, world) if bar
      world.set_cell 3, 1, TOLD_CELL if written
      PackFirstColorSolidGames.emit_fade_loop(self, world, color_screen.palette, walked: walked, kept: true, black_moves: black_moves,
                                                                             belt: belt)
    end
    b.finalize_program
    [b.program, b.made_data_pack_file]
  end

  # The answer key. Every bank is a list of five, a colour nothing draws and then the bank's four,
  # each cell's places counted from 1.
  private def solid_by_hand(color_screen, walked: false, black_moves: false)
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
      PackFirstColorSolidGames.emit_fade_loop(self, world, color_screen.palette, walked: walked, kept: false, black_moves: black_moves,
                                                                             banks: used)
    end
    b.finalize_program
    b.program
  end
end

# Played on each console whose backgrounds keep a bank's first colour as its own (the Color's).
module PackFirstColorSolidTests
  include PackFirstColorSolidGames

  private def map_of(program, screen, frames, player: game_player) = map_pixels(player.run(program, frames: frames).screen, screen)

  # +rows+ of the interpreter's colours as this run's console shows them, to set beside what its
  # build shows.
  private def console_colors(rows)
    console = VBlank::Console.described(game_console)
    rows.map { |row| row.map { |color| console.shown(color) } }
  end

  def test_place_zero_of_a_cell_shows_its_banks_first_colour
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      shown = map_of(solid_game(from, SOLID_SCREEN), SOLID_SCREEN, 3)

      assert_equal console_colors(map_of(solid_by_hand(SOLID_SCREEN), SOLID_SCREEN, 3, player: VBlank::IR::Backends::Reference.new)), shown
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

  # The group shows the picture a pass asks for in the gap after that pass. Pass n asks for picture
  # n - 1, so after n frames the screen shows it.
  def test_tiles_taking_turns_show_their_banks_first_colour_at_place_zero_while_the_banks_are_walked
    Dir.mktmpdir do |folder|
      in_map = screen_with_told_cell(in_map: true)
      from = color_original(folder, screen_with_told_cell(in_map: false))
      program = solid_game(from, screen_with_told_cell(in_map: false), set_cells: [TOLD_CELL], written: true, walked: true, turning: true)

      (2..(FADE_STEPS + 3)).each do |frames|
        picture = (frames - 1) % BELT_LENGTH
        by_hand = solid_by_hand(screen_showing(in_map, picture), walked: true)

        assert_equal map_of(program_played(by_hand), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     map_of(program_played(program), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     "after #{frames} frames"
        map_of(program, SOLID_SCREEN, frames)
      end
    end
  end

  # The same with the banks left as they are, so it is played where a build does not change the
  # colors of such a background.
  def test_tiles_taking_turns_show_their_banks_first_colour_at_place_zero
    Dir.mktmpdir do |folder|
      in_map = screen_with_told_cell(in_map: true)
      from = color_original(folder, screen_with_told_cell(in_map: false))
      program = solid_game(from, screen_with_told_cell(in_map: false), set_cells: [TOLD_CELL], written: true, turning: true)

      (2..(BELT_LENGTH + 2)).each do |frames|
        by_hand = solid_by_hand(screen_showing(in_map, (frames - 1) % BELT_LENGTH))

        assert_equal map_of(program_played(by_hand), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     map_of(program_played(program), SOLID_SCREEN, frames, player: VBlank::IR::Backends::Reference.new),
                     "after #{frames} frames"
        map_of(program, SOLID_SCREEN, frames)
      end
    end
  end

  def test_a_background_not_told_first_color_solid_is_played_with_place_zero_showing_the_backdrop
    Dir.mktmpdir do |folder|
      shown = map_of(solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, solid: false), SOLID_SCREEN, 3)

      # The first pixel of cell 0 is place 0: see-through, so it is the backdrop past the map.
      assert_equal shown.first.last, shown.first.first
    end
  end

  # Every cell is in bank 0, whose first color starts as the backdrop and leaves it as the banks are
  # walked, one tile taking turns. An empty cell past the map must keep the backdrop, so the bank's
  # palette cannot be the one an empty cell is drawn from.
  def test_a_bank_that_starts_black_leaves_the_backdrop_past_the_map_as_it_is_walked
    Dir.mktmpdir do |folder|
      in_map = screen_in_bank_zero_from_black
      from = color_original(folder, in_map)
      program = solid_game(from, in_map, walked: true, black_moves: true, turning: true)

      (2..(FADE_STEPS + 3)).each do |frames|
        picture = (frames - 1) % BELT_LENGTH
        by_hand = solid_by_hand(screen_showing(in_map, picture), walked: true, black_moves: true)

        assert_equal map_of(program_played(by_hand), in_map, frames, player: VBlank::IR::Backends::Reference.new),
                     map_of(program_played(program), in_map, frames, player: VBlank::IR::Backends::Reference.new),
                     "after #{frames} frames"
        map_of(program, in_map, frames)
      end
    end
  end

  # The fade moves a bank's first color, which `color_walk` keeps as it is, so the bar that shares
  # the background's colors has to move it too.
  def test_a_bar_that_shares_the_colors_follows_a_fade_that_moves_a_banks_first_colour
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      program = solid_game(from, SOLID_SCREEN, walked: true, bar: true)
      shown = ->(frames) { game_player.run(program, frames: frames).screen.pixel(0, PackFirstColorSolidGames::BAR_TOP) }

      refute_equal shown.(2), shown.(FADE_STEPS + 2), "the bar's first pixel is place 0 of its bank, which the fade moves"
    end
  end

  # SOLID_SCREEN with every cell in bank 0, whose first color is black, the backdrop.
  private def screen_in_bank_zero_from_black
    SOLID_SCREEN.with(palette: [0, *SOLID_SCREEN.palette.drop(1)],
                      cells: SOLID_SCREEN.cells.map { |tile, attributes| [tile, attributes & ~7] })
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

  def test_first_color_solid_with_tiles_taking_turns_is_refused_naming_the_console
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, turning: true).copy.tap { |copy| copy.console = game_console }
      error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
        VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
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

# A background told both `first_color_solid: true` and `cells_in_front: true`, on a console whose
# build keeps the first colour in another place of the palette: a sprite under a cell marked in
# front would not show at place 0, so the build refuses the game. The Color's run draws it
# (test/console/gbc/vblank/builder/test_pack_background_first_color_in_front_on_the_color.rb).
module PackFirstColorSolidInFrontRefusedTests
  include PackFirstColorSolidGames

  def test_first_color_solid_with_a_sprite_under_cells_in_front_is_refused_naming_the_console
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, cells_in_front: true)
      built = program.copy.tap { |copy| copy.console = game_console }
      error = assert_raises(VBlank::IR::Backends::NotMadeYet) do
        VBlank::Console.for(game_console).builder.cartridge_for(built, title: "REFUSED")
      end

      assert_includes error.message, "`first_color_solid: true` and `cells_in_front: true`"
      assert_includes error.message, VBlank::Console.described(game_console).title
    end
  end

  # A cell in front is drawn over the sprites by a place in the console's order that is over the
  # other backgrounds too, so place 0 kept as a colour would cover a background in front of it.
  def test_first_color_solid_with_cells_in_front_behind_another_background_is_refused_naming_the_console
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, cells_in_front: true, background_in_front: true)
      built = program.copy.tap { |copy| copy.console = game_console }
      error = assert_raises(VBlank::IR::Backends::NotMadeYet) do
        VBlank::Console.for(game_console).builder.cartridge_for(built, title: "REFUSED")
      end

      assert_includes error.message, "another background in front of it"
      assert_includes error.message, VBlank::Console.described(game_console).title
    end
  end

  # A status bar is over the backgrounds by its rows, not by that order, so it is not refused.
  def test_first_color_solid_with_cells_in_front_under_a_status_bar_is_played
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      program = solid_built(from, SOLID_SCREEN, cells_in_front: true, background_in_front: false, bar_in_front: true,
                                               marker: false).first

      game_player.run(program, frames: 3)
    end
  end
end
