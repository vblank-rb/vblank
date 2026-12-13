# frozen_string_literal: true

require "test_helper"

# A Color game that sets cells from a loop keeps a copy of each background map in work memory, the
# shadow (GBC::Lowering::Picture#shadow_map?, Runtime::Picture::SHADOW_BANK). Every cell the game
# changes is stored there as well, and a map put up fills it, so the shadow always holds what the
# map shows once the blank has written the cells. These tests read the shadow back from the
# emulator, a bank at a time, and hold it to video memory, which the checked run holds to the
# interpreter's picture.
class TestGBCShadowMap < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Picture = GBC::Runtime::Picture

  CELLS_PER_MAP = 32 * 32
  # Video memory as the emulator gives it: bank 0's 8K, then bank 1's. A map's tiles are at 0x1800
  # (0x9800) and 0x1C00 (0x9C00) in a bank, its colours at the same place in the other bank.
  BANK_BYTES = 0x2000
  MAP_AT = { background: 0x1800, bar: 0x1C00 }.freeze
  # Passes the game plays before it is read, enough for the blank to have written every cell.
  FRAMES = 40

  def test_a_background_changed_from_a_loop_is_in_the_shadow_as_the_screen_shows_it
    reader = played(shadow_game)

    assert_shadow_matches_video_memory reader, :background
  end

  def test_the_cells_of_a_status_bar_changed_from_a_loop_are_in_the_shadow_as_the_bar_shows_them
    reader = played(shadow_game)

    assert_shadow_matches_video_memory reader, :bar
  end

  def test_the_shadow_is_in_the_bank_the_runtime_names
    assert_equal 6, Picture::SHADOW_BANK
    assert_equal 0xD000, Picture::SHADOW_AT
  end

  private def played(program_block)
    rom = program_block
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, vars: rom.var_addresses)
    reader.step(FRAMES)
    reader
  end

  private def assert_shadow_matches_video_memory(reader, which)
    video = reader.video_ram
    at = MAP_AT.fetch(which)
    shadow_at = Picture::SHADOW_AT + (which == :bar ? CELLS_PER_MAP : 0)
    colors_at = shadow_at + Picture::SHADOW_COLORS_FROM
    tiles = reader.work_bank_bytes(Picture::SHADOW_BANK, shadow_at, CELLS_PER_MAP)
    colors = reader.work_bank_bytes(Picture::SHADOW_BANK, colors_at, CELLS_PER_MAP)

    kinds = tiles.byteslice(0, rows_shown(which) * 32).bytes.uniq.length
    assert_operator kinds, :>=, 2, "the #{which} was meant to show more than one kind of tile"
    assert_equal video.byteslice(at, rows_shown(which) * 32).bytes, tiles.byteslice(0, rows_shown(which) * 32).bytes,
                 "the #{which}'s tiles in the shadow differ from video memory"
    assert_equal video.byteslice(BANK_BYTES + at, rows_shown(which) * 32).bytes,
                 colors.byteslice(0, rows_shown(which) * 32).bytes,
                 "the #{which}'s colours in the shadow differ from video memory"
  end

  # The rows of the map the game fills: the others are empty, and the shadow is too.
  private def rows_shown(which) = which == :bar ? 4 : 32

  # A background of two kinds of tile in stripes, and a bar of four rows, each of which a loop
  # changes cells of on the third pass: far more cells than the first list of cells holds, so the
  # shadow has to get the ones the far list takes too.
  private def shadow_game
    VBlank.build("SHADOW", console: :gbc, out: nil, err: nil) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: :set, map: Array.new(32) { |row| (row.even? ? "#." : ".#") * 16 }
      board = status_bar :bar, tiles: :set, map: Array.new(4) { "#" * 20 }, top: 128
      passes = var :passes, 0
      at = var :at, 0
      game_loop do
        passes += 1
        if passes == 3
          at = 0
          repeat(360) do
            field.set_tile at % 20, at / 20, "g"
            at += 1
          end
          at = 0
          repeat(80) do
            board.set_tile at % 20, at / 20, "."
            at += 1
          end
        end
      end
    end
  end
end
