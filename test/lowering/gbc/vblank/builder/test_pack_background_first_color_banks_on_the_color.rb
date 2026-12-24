# frozen_string_literal: true

require "pack_first_color_solid_tests"

# How many of the Color's eight background palettes a background told `first_color_solid: true`
# takes. An empty cell shows its palette's first colour, so a palette that starts with the backdrop
# is kept first for the cells the map leaves empty. A bank whose first colour is not the backdrop
# cannot be that palette, so seven banks of such colours need an eighth palette of the backdrop
# alone, and eight need a ninth, which the Color does not have: the build refuses that in words. A
# bank that starts with the backdrop is the first palette itself, and eight banks fit.
class TestPackBackgroundFirstColorBanksOnTheColor < Minitest::Test
  include PackFirstColorSolidGames

  EIGHT_SOLID_SCREEN = SOLID_SCREEN.with(cells: EIGHT_BANKS_SCREEN.cells, video: EIGHT_BANKS_SCREEN.video, across: 8)
  # Bank 0 starts with black, the backdrop.
  EIGHT_WITH_BACKDROP_FIRST = EIGHT_SOLID_SCREEN.with(palette: [0, *EIGHT_SOLID_SCREEN.palette.drop(1)])
  VBlank::Testing::InRactors.share_constants(self)

  def test_seven_banks_that_do_not_start_with_the_backdrop_fit_beside_a_palette_of_the_backdrop
    Dir.mktmpdir do |folder|
      game_player.run(solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, walked: true), frames: FADE_STEPS + 2)
    end
  end

  def test_eight_banks_that_do_not_start_with_the_backdrop_are_refused_naming_the_eight_lists
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_SOLID_SCREEN), EIGHT_SOLID_SCREEN)
      error = assert_raises(VBlank::IR::Backends::GBC::LoweringError) { game_player.run(program, frames: 3) }

      assert_includes error.message, "8 lists of colours"
    end
  end

  # A bank that starts with the backdrop is the first palette, whose first colour the empty cells show,
  # so a fade that moves that colour needs a palette of the backdrop beside it: a ninth.
  def test_a_fade_that_moves_the_first_palettes_backdrop_is_refused
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_WITH_BACKDROP_FIRST), EIGHT_WITH_BACKDROP_FIRST, walked: true, black_moves: true)
      error = assert_raises(VBlank::IR::Backends::GBC::LoweringError) { game_player.run(program, frames: FADE_STEPS + 2) }

      assert_includes error.message, "8 lists of colours"
    end
  end

  # The tiles taking turns are drawn from the palettes of the banks their cells name, so they take
  # none of their own: a ninth would be refused.
  def test_eight_banks_with_tiles_taking_turns_fit
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_WITH_BACKDROP_FIRST), EIGHT_WITH_BACKDROP_FIRST, walked: true, turning: true)

      game_player.run(program, frames: FADE_STEPS + 2)
    end
  end

  # A background that covers the screen shows no empty cell, so any bank can be the first palette,
  # and the palettes of a tile that takes turns are made so too. No bank here starts with the
  # backdrop, and the tile draws all eight.
  def test_eight_banks_on_a_covered_screen_fit_with_a_tile_taking_turns
    Dir.mktmpdir do |folder|
      program = covered_screen_game(color_original(folder, SOLID_SCREEN))
      program.console = :gbc

      VBlank::IR::Backends::GBC.new.build(program)
    end
  end

  # A background of 20 by 18 cells, each tile 1 in a bank of its own turn, walked, the tile taking
  # turns through pictures.
  private def covered_screen_game(from)
    cells = 20 * 18
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: 4
        slots.colors :palette, at: COLORS_AT, count: SOLID_PALETTE.length
        slots.map_cells :map, count: cells
        slots.fill_from_copy do |_, filled|
          repeat(cells) { |at| filled[:map].write_cell(at, tile: 1, bank: at % 8) }
        end
      end
      belt = tile_pictures :belt, tiles: { pack[:video].tile(1) => [pack[:video].tile(2), pack[:video].tile(3)] }
      world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 20, first_color_solid: true
      PackFirstColorSolidGames.emit_fade_loop(self, world, SOLID_PALETTE, walked: true, kept: true, belt: belt)
    end
    b.finalize_program
    b.program
  end

  def test_eight_banks_one_of_which_starts_with_the_backdrop_fit
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_WITH_BACKDROP_FIRST), EIGHT_WITH_BACKDROP_FIRST, walked: true)

      game_player.run(program, frames: FADE_STEPS + 2)
    end
  end
end
