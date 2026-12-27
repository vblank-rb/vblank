# frozen_string_literal: true

require "test_helper"
require "snes_frames"
require "stringio"

# What a big map (a map bigger than 64×64 cells, or maps of different sizes) cannot be on the Super
# Nintendo, each refused in words naming the hardware it lacks. What one can be is in
# test/console/snes/vblank/builder/test_big_maps_on_the_super_nintendo.rb.
class TestSNESBigMapRefusals < Minitest::Test
  include SNESFrames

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

  # The same, each map in a scene of its own, since a screen shows two backgrounds.
  def self.changed_map_scenes(sizes)
    proc do
      screen :tiled
      TestSNESBigMapRefusals.tileset(self)
      state = 0
      names = sizes.each_index.map { |at| :"room#{at}" }
      maps = sizes.map { |columns, rows| Array.new(rows) { "#" * columns } }
      maps.each_with_index do |cells, at|
        scene(names[at]) do
          map = background :"map#{at}", tiles: :ground, map: cells
          map.set_tile 1, 1, "#"
        end
      end
      game_loop { call(names.each_with_index.to_h { |name, at| [at, name] }, number: state) }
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

  # The changed maps are placed the largest first, so whether they fit is not a matter of the
  # order the game declares them in.
  def test_changed_maps_fit_in_whichever_order_they_are_declared
    sizes = [[200, 100], [100, 100], [229, 100]]
    sizes.permutation.each do |order|
      game = VBlank.game("THREE MAPS", consoles: %i[snes], &TestSNESBigMapRefusals.changed_map_scenes(order))
      game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    end
  end

  # Four maps here fit only as the first and the third in one half of work memory and the second
  # and the fourth in the other, which is not where placing the largest first puts them.
  def test_changed_maps_fit_in_any_split_between_the_two_halves
    sizes = [[125, 100], [110, 100], [175, 100], [150, 100]]
    sizes.permutation.each do |order|
      game = VBlank.game("FOUR MAPS", consoles: %i[snes], &TestSNESBigMapRefusals.changed_map_scenes(order))
      game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    end
  end

  # A list is in one half of work memory or the other too, so it goes beside whichever map
  # leaves it room, and it keeps its numbers there.
  def test_a_list_moves_to_the_half_that_leaves_the_changed_maps_room
    game = VBlank.game("LIST AND MAPS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      trail = list :trail, capacity: 5000
      wide = background :wide, tiles: :ground, map: Array.new(100) { "r" * 225 }
      marks = background :marks, tiles: :ground, map: Array.new(100) { " " * 200 }
      total = 0
      game_loop do
        trail.push(total) if trail.length < 20
        total = 0
        trail.each { |number| total += number + 1 }
        wide.set_tile 2, 2, "b"
        marks.set_tile 4, 4, "w"
        draw_number total, 8, 80, :white
      end
    end

    # What this asks is that no frame is wrong, not how soon the number drawn follows its pass.
    assert_every_frame_whole(game, passes: 30, late_frames: 30)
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
