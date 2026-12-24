# frozen_string_literal: true

require "test_helper"
require "compiled_game"
require "pack_background_tests"

# A field of the made-up Color original from the data pack, every bank walked from black by one
# number, and a status bar of pictures of its tiles in the first bank's list, sharing its colours.
module SharesPackColorsGame
  include PackBackgroundGames

  # A row on every console's screen, the Color's (144 rows) among them: the game names no console.
  BAR_TOP = 128

  private def shares_pack_program(from, options: VBlank::Cartridge::Options.new, solid: false, turning: false)
    shares_pack_built(from, options: options, solid: solid, turning: turning).first
  end

  # The program and the pack file its build made. With +turning+ tile 2 of the field takes turns
  # through pictures of the original's tiles, one a pass.
  private def shares_pack_built(from, options: VBlank::Cartridge::Options.new, solid: false, turning: false)
    cells = COLOR_SCREEN.cells.length
    told = solid ? { first_color_solid: true } : {}
    game = compiled_evaluated(options) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: COLOR_SCREEN.video.length
        slots.tiles :marks, at: TILES_AT, count: 4
        slots.colors :palette, at: COLORS_AT, count: COLOR_SCREEN.palette.length
        slots.map_cells :map, count: cells
        slots.fill_from_copy do |copy, filled|
          repeat(cells) do |at|
            filled[:map].write_cell(at, tile: copy.byte(COLOR_TILE_MAP_AT + at), bank: copy.byte(COLOR_ATTRIBUTES_AT + at) & 7)
          end
        end
      end
      if turning
        belt = tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:video].tiles(0, across: 4) }
      end
      world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: COLOR_SCREEN.across,
                                 **told
      image :mark_one, width: 8, height: 8, colors: :palette_0, places: pack[:video].tile(1), **told
      image :mark_two, width: 8, height: 8, colors: :palette_0, places: pack[:marks].tile(2), **told
      tiles :marks_tiles, "1" => :mark_one, "2" => :mark_two
      status_bar :score, tiles: :marks_tiles, map: ["12" * 10, "12" * 10], top: BAR_TOP,
                         shares_colors_with: world
      walks = (0...(COLOR_PALETTE.length / COLOR_BANK_SIZE)).to_h do |at|
        [:"palette_#{at}", color_walk(:"palette_#{at}", from: :black, steps: COLOR_WALK_STEPS)]
      end
      step = var :step, 0
      game_loop do
        world.draw_with(walks, showing: step)
        belt&.show(step % 4)
        wait_vblank
        step = step + 1
      end
    end
    [game.program, game.made_data_pack_file]
  end
end
