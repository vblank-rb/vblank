# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a big map (a map bigger than 64×64 cells, or maps of different sizes) cannot be on the Sega
# Genesis, each refused in words naming what the console lacks. What one can be is in
# test/console/genesis/vblank/builder/test_big_maps_on_the_genesis.rb.
class TestGenesisBigMapRefusals < Minitest::Test
  private def refusal(&block)
    game = VBlank.game("BIGREFUSED", consoles: %i[genesis], &block)
    assert_raises(VBlank::BuildError) do
      game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    end.message
  end

  # A green tile for +builder+ to draw its maps with.
  def self.tileset(builder)
    builder.instance_eval do
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile
    end
  end

  # 300 tiles, each of its own dots, named by the letters from "a" on in the character set.
  def self.many_tiles(builder)
    letters = Array.new(300) { |i| (0x4E00 + i).chr(Encoding::UTF_8) }
    builder.instance_eval do
      letters.each_with_index do |_, i|
        rows = Array.new(8) { |row| row < 2 ? i.digits(2).fill(0, i.digits(2).size...16)[(row * 8), 8] : [0] * 8 }
        image(:"dots#{i}", "#" => :green, "." => :blue) { rows.map { |bits| bits.map { |bit| bit == 1 ? "#" : "." }.join }.join("\n") }
      end
      tiles :dots, letters.each_with_index.to_h { |letter, i| [letter, :"dots#{i}"] }
    end
    letters
  end

  def test_a_map_wider_than_the_build_holds_is_refused
    message = refusal do
      screen :tiled
      TestGenesisBigMapRefusals.tileset(self)
      background :level, tiles: :ground, map: ["#" * 8200]
      game_loop { }
    end

    assert_match(/more than 8192 cells across or down/, message)
  end

  # Each changed cell of a big map says which of the written words it holds, in a byte at most.
  def test_more_tiles_written_to_a_big_map_than_a_byte_tells_apart_are_refused
    message = refusal do
      screen :tiled
      letters = TestGenesisBigMapRefusals.many_tiles(self)
      level = background :level, tiles: :dots, map: [letters.first * 100] * 100
      which = 0
      game_loop do
        which += 1
        level.set_tile 1, 1, which
      end
    end

    assert_match(/`set_tile`/, message)
    assert_match(/more than 255 different cells/, message)
  end

  def test_a_changed_map_bigger_than_work_memory_keeps_is_refused
    message = refusal do
      screen :tiled
      TestGenesisBigMapRefusals.tileset(self)
      level = background :level, tiles: :ground, map: Array.new(2000) { "#" * 2000 }
      game_loop { level.set_tile 1, 1, "#" }
    end

    assert_match(/work RAM/, message)
    assert_match(/background :level/, message)
  end

  # A green tile's map, +columns+ by +rows+ cells.
  def self.solid(columns, rows) = Array.new(rows) { "#" * columns }

  # What fills work memory in a game that changes big maps is those maps, so the refusal names
  # each with its size.
  def test_two_changed_maps_too_big_together_are_both_named
    message = refusal do
      screen :tiled
      TestGenesisBigMapRefusals.tileset(self)
      sea = background :sea, tiles: :ground, map: TestGenesisBigMapRefusals.solid(400, 300)
      land = background :land, tiles: :ground, map: TestGenesisBigMapRefusals.solid(400, 300)
      game_loop do
        sea.set_tile 1, 1, "#"
        land.set_tile 1, 1, "#"
      end
    end

    assert_match(/background :sea \(120000 cells\)/, message)
    assert_match(/background :land \(120000 cells\)/, message)
    assert_match(/`set_tile`/, message)
    refute_match(/painted screen/, message)
  end

  # Here it is the copy of a plane's map that finds no room, which the game never asked for by name.
  def test_a_refusal_names_no_part_of_the_runtime
    message = refusal do
      screen :tiled
      TestGenesisBigMapRefusals.tileset(self)
      wide = background :wide, tiles: :ground, map: TestGenesisBigMapRefusals.solid(2000, 100)
      near = background :near, tiles: :ground, map: TestGenesisBigMapRefusals.solid(300, 40)
      game_loop do
        wide.set_tile 1, 1, "#"
        near.set_tile 1, 1, "#"
      end
    end

    refute_match(/\brt\b/i, message)
    assert_match(/background :wide \(200000 cells\)/, message)
    assert_match(/background :near \(12000 cells\)/, message)
  end
end
