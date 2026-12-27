# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a big map (a map bigger than 64×64 cells, or maps of different sizes) cannot be on the Super
# Nintendo, each refused in words naming the hardware it lacks. What one can be is in
# test/console/snes/vblank/builder/test_big_maps_on_the_super_nintendo.rb.
class TestSNESBigMapRefusals < Minitest::Test
  private def refusal(&block)
    game = VBlank.game("BIGREFUSED", consoles: %i[snes], &block)
    assert_raises(VBlank::BuildError) do
      game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    end.message
  end

  # A column of red and green tiles for +builder+ to draw its maps with.
  def self.tileset(builder)
    builder.instance_eval do
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile
    end
  end

  def test_a_map_wider_than_the_build_holds_is_refused
    message = refusal do
      screen :tiled
      TestSNESBigMapRefusals.tileset(self)
      background :level, tiles: :ground, map: ["#" * 8200]
      game_loop { }
    end

    assert_match(/more than 8192 cells across or down/, message)
  end

  # A changed map is kept in work memory, which holds 64K of it.
  def test_a_changed_map_bigger_than_work_memory_keeps_is_refused
    message = refusal do
      screen :tiled
      TestSNESBigMapRefusals.tileset(self)
      level = background :level, tiles: :ground, map: Array.new(200) { "#" * 200 }
      game_loop { level.set_tile 1, 1, "#" }
    end

    assert_match(/`set_tile`/, message)
    assert_match(/128K of work memory/, message)
  end

  # A game with a map of +sizes+ (cells across and down) on each of its backgrounds, a cell of
  # each changed every pass.
  def self.changed_maps(sizes)
    proc do
      screen :tiled
      TestSNESBigMapRefusals.tileset(self)
      maps = sizes.each_with_index.map do |(columns, rows), at|
        background :"map#{at}", tiles: :ground, map: Array.new(rows) { "#" * columns }
      end
      game_loop { maps.each { |map| map.set_tile 1, 1, "#" } }
    end
  end

  # The changed maps share the work memory, so two that are each small enough can be too big
  # together, and the refusal says which maps they are.
  def test_changed_maps_too_big_together_are_refused_naming_them
    message = refusal(&TestSNESBigMapRefusals.changed_maps([[300, 100], [300, 100]]))

    assert_match(/:map0 \(30000 cells\) and .*:map1 \(30000 cells\)/, message)
    assert_match(/32,768 cells fit in one half, and about 23,000 in the other/, message)
    refute_match(/A list is the usual cause/, message)
  end

  # A map is in one half of work memory or the other, so two can be too big for the pair of them
  # while the cells of both would fit in all.
  def test_two_changed_maps_that_need_a_half_each_are_refused
    message = refusal(&TestSNESBigMapRefusals.changed_maps([[170, 150], [170, 150]]))

    assert_match(/:map1 \(25500 cells\)/, message)
  end

  # One changed map takes a half of work memory, and a second of 23,000 cells fits in what the
  # other half has left, in whichever order the two are given.
  def test_a_second_changed_map_fits_beside_a_full_one
    [[[256, 128], [150, 150]], [[150, 150], [256, 128]]].each do |sizes|
      game = VBlank.game("TWO MAPS", consoles: %i[snes], &TestSNESBigMapRefusals.changed_maps(sizes))
      game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    end
  end

  # The third layer's map is one screen of 32×32 cells, with no room for the columns a view scrolled
  # across a big map shows.
  def test_a_big_map_on_the_third_layer_is_refused
    message = refusal do
      screen :tiled
      TestSNESBigMapRefusals.tileset(self)
      layers :back, :middle, :front
      layer(:back) { background :sky, tiles: :ground, map: ["#"] * 8 }
      layer(:middle) { background :hills, tiles: :ground, map: ["#"] * 8 }
      layer(:front) { background :score, tiles: :ground, map: Array.new(100) { "#" * 100 }, above_row: 32 }
      game_loop { }
    end

    assert_match(/third layer's map holds one screen of 32×32 cells/, message)
  end
end
