# frozen_string_literal: true

require "stringio"
require "pack_first_color_solid_tests"

# What a background from the data pack told `first_color_solid: true` costs the Color, against the
# same background without it. The cartridge keeps the same tiles either way: a pixel of place 0 is
# colour number 0 of its palette whether that colour is the backdrop or the bank's own. What
# differs is the colour written into place 0 of each palette, one more of the four a bank
# holds, so a fade writes one colour more for each bank it moves, and none while the screen is still.
class TestGBCFirstColorSolidCost < Minitest::Test
  include PackFirstColorSolidGames

  # The game of the tests, fading every bank by the lists of its steps a pass when +fading+.
  private def cost_game(from, solid:, fading:)
    color_screen = SOLID_SCREEN
    cells = color_screen.cells.length
    settings = solid ? { first_color_solid: true } : {}
    VBlank.game("FIRST COLOR #{solid} #{fading}", consoles: %i[gbc]) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: color_screen.video.length
        slots.colors :palette, at: COLORS_AT, count: color_screen.palette.length
        slots.map_cells :map, count: cells
        slots.fill_from_copy do |copy, filled|
          repeat(cells) do |at|
            attributes = copy.byte(COLOR_ATTRIBUTES_AT + at)
            filled[:map].write_cell(at, tile: copy.byte(COLOR_TILE_MAP_AT + at) + (((attributes >> 3) & 1) * COLOR_BANK_TILES),
                                        bank: attributes & 7, mirrored: attributes >> 5, upside_down: attributes >> 6)
          end
        end
      end
      world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: color_screen.across, **settings
      banks = color_screen.palette.each_slice(COLOR_BANK_SIZE).to_a
      steps = (0...banks.length).to_h do |at|
        [:"palette_#{at}", (0..FADE_STEPS).map do |step|
          colors :"fade_#{at}_#{step}", PackFirstColorSolidGames.fade_colors(banks.fetch(at), step)
          :"fade_#{at}_#{step}"
        end]
      end
      step = var :step, 0
      game_loop do
        world.draw_with(steps, showing: step) if fading
        wait_vblank
        step.store!((step + 1) % (FADE_STEPS + 1))
      end
    end
  end

  private def idle_share(game)
    game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false).profile(out: StringIO.new, frames: 60).idle_share
  end

  private def code_bytes(game) = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false).bytes.bytesize

  def test_a_still_screen_costs_the_same_with_or_without_it
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      with = idle_share(cost_game(from, solid: true, fading: false))
      without = idle_share(cost_game(from, solid: false, fading: false))

      assert_in_delta without, with, 0.001, "a still screen with it leaves #{with} of a frame and without it #{without}"
    end
  end

  # Measured on this build (60 frames, seven banks moved every pass): 0.9189 of a frame left with it,
  # 0.9205 without, 0.0016 of a frame, the one colour of seven banks. The bound is twice that. The
  # budget is the console's own way: a palette is four colours, and a game that fades its screen
  # writes all four of each through the colour data register (Pan Docs, "Palettes"), which is what the
  # build writes with the setting and one colour fewer a bank without it.
  MOST_FRAME_A_FADE_PASS_COSTS_MORE = 0.0035

  def test_a_fade_pass_costs_one_colour_more_a_bank_moved
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      with = idle_share(cost_game(from, solid: true, fading: true))
      without = idle_share(cost_game(from, solid: false, fading: true))

      assert_operator without - with, :<, MOST_FRAME_A_FADE_PASS_COSTS_MORE
      assert_operator without - with, :>=, 0, "the colour written is not free"
    end
  end

  def test_the_cartridge_holds_the_same_bytes_with_or_without_it
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)

      assert_equal code_bytes(cost_game(from, solid: false, fading: true)), code_bytes(cost_game(from, solid: true, fading: true))
    end
  end
end
