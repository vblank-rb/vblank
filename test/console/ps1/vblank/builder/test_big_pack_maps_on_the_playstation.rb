# frozen_string_literal: true

require "test_helper"
require "differential"
require "pack_background_tests"

# A background from a data pack whose map is bigger than a plane, on the PlayStation, with each cell
# turned and coloured as its map cell names it: mirrored, upside down, and in either of two banks of
# colours. The cells that come into view are copied from the sheet of tiles, so the sheet holds each
# tile as turned and coloured as any cell shows it.
class TestBigPackMapsOnThePlayStation < Minitest::Test
  include Differential

  ACROSS = 100
  DOWN = 40
  COLORS_AT = PackBackgroundGames::COLORS_AT
  TILES_AT = PackBackgroundGames::TILES_AT
  MAP_AT = 0x1000

  # A made-up Advance original holding the tiles, the two banks and a map of +words+.
  private def original(folder, tiles, words)
    copy = "\0".b * (MAP_AT + (words.length * 2))
    copy[COLORS_AT, 64] = PackBackgroundGames::BANKS.flatten.pack("v*")
    copy[TILES_AT, tiles.bytesize] = tiles
    copy[MAP_AT, words.length * 2] = words.pack("v*")
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :gba,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # A game walking a map of +words+ diagonally, +step+ pixels each way a pass.
  private def game(folder, words, step)
    tiles = PackBackgroundGames::PLACES.map(&PackBackgroundGames::LOW_HALF_FIRST).join
    from = original(folder, tiles, words)
    count = PackBackgroundGames::PLACES.length
    across = ACROSS
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: count, colors: 16
        slots.numbers :map, at: MAP_AT, count: words.length, width: :half, signed: false
        slots.colors :palette, at: COLORS_AT, count: 32
      end
      world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: across, cell: 8
      x = 0
      game_loop do
        x += step
        world.scroll_to x, x / 3
      end
    end
    b.finalize_program
    b.program
  end

  # Cells of every tile, turned every way and in either bank, scattered.
  private def scattered_words
    random = Random.new(11)
    Array.new(ACROSS * DOWN) do
      PackBackgroundGames::ADVANCE_CELL.(random.rand(4), bank: random.rand(2), mirrored: random.rand(2) == 1,
                                                         upside_down: random.rand(2) == 1)
    end
  end

  def test_turned_and_coloured_cells_scroll_in_as_the_map_names_them
    Dir.mktmpdir do |folder|
      program = game(folder, scattered_words, 7)

      [1, 12, 40, 70].each { |frames| assert_backends_agree(program, frames: frames, name: "BIGPK") }
    end
  end
end
