# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a map bigger than a plane costs on the PlayStation (Runtime::BigMaps), beside what an
# ordinary 64x64 map costs. The console has no tile hardware: its official library kept such a map
# in main memory and sent the cells the screen shows to the graphics chip as sprites on every frame
# (libgs: GsSortBg, with cells of the size the game gives it, and GsSortFixBg16, with cells of 16
# by 16): for a layer on a screen of 320 by 240, about 1,270 sprites with cells of 8 by 8, the size
# here, and about 336 with cells of 16 by 16. Here the cells are copied into video memory as they
# come into view (psx-spx, "GPU VRAM to VRAM Blits"), so a view standing still copies nothing, a
# view crossing a cell copies a column or a row, and only a jump copies them all, once.
#
# An ordinary map is whole in video memory and moving its view costs nothing, so the budgets are
# shares of a frame more than it: each measured, with room over, and far under a frame.
class TestPS1BigMapCost < Minitest::Test
  FRAMES = 60

  # A game showing a map +columns+ by +rows+ cells of two colors scattered, its view moving +step+
  # pixels each way a pass, or jumping between two places every pass with +jump+. +changed+ sets a
  # cell of it every pass.
  def self.map_game(columns, rows, step: 0, jump: false, changed: false)
    VBlank.game("BIG MAP COST", consoles: %i[ps1]) do
      screen :tiled
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      random = Random.new(3)
      map = Array.new(rows) { Array.new(columns) { random.rand(2).zero? ? "#" : "r" }.join }
      ground = background :ground, tiles: :ground, map: map
      x = 8
      y = 8
      pass = 0
      game_loop do
        pass += 1
        x += step
        y += step
        if x > 160
          x = 8
          y = 8
        end
        if jump
          x = pass % 2 == 0 ? 8 : 160
          y = x
        end
        ground.set_tile x / 8, 3, "#" if changed
        ground.scroll_to x, y
      end
    end
  end

  # A level +columns+ cells wide that the camera runs along +speed+ pixels a pass, 60 sprites in an
  # Array moving with it, and a song playing.
  def self.platformer(columns, speed:)
    VBlank.game("BIG PLATFORMER", consoles: %i[ps1]) do
      screen :tiled
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:hero_art, "#" => :yellow) { (["#" * 16] * 16).join("\n") }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      random = Random.new(3)
      background :ground, tiles: :ground, map: Array.new(30) { Array.new(columns) { random.rand(2).zero? ? "#" : "r" }.join }
      song(:tune) do |s|
        s.voice(:lead) { |v| 8.times { |i| v.note(i.even? ? :C4 : :E4, :eighth) } }
        s.voice(:bass) { |v| 4.times { v.note :C3, :quarter } }
      end
      heroes = Array.new(60) { |i| sprite :"hero#{i}", image: :hero_art, at: [(i % 10) * 30, (i / 10) * 40] }
      x = 0
      pass = 0
      play_song :tune
      game_loop do
        pass += 1
        x += speed
        x = 0 if x > (columns * 8) - 320
        heroes.each_with_index { |hero, i| hero.move_to x + ((i % 10) * 30) + (pass % 16), (i / 10) * 40 }
        camera x, 0
      end
    end
  end

  private def built(game) = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)

  # The share of each frame +game+ works for, every pass of which must take one frame.
  private def busy(game)
    result = built(game).profile(out: StringIO.new, frames: FRAMES)

    assert_equal({ 1 => FRAMES }, result.passes_by_frames)
    1 - result.idle_share
  end

  # How much more of each frame the map 300 by 200 cells takes than the 64 by 64 one, both played
  # as +how+ says.
  private def more_than_ordinary(**how)
    busy(TestPS1BigMapCost.map_game(300, 200, **how)) - busy(TestPS1BigMapCost.map_game(64, 64, **how))
  end

  # Nothing is copied. The difference is the backdrop, filled behind a map that does not cover its
  # plane, as behind any map with empty cells: past a big map's edge the backdrop shows.
  def test_a_still_view_costs_no_more_than_an_ordinary_map_and_its_backdrop
    more = more_than_ordinary

    assert_operator more, :<=, 0.02, "a still view takes #{more.round(4)} of a frame more"
  end

  # A pass moving 8 pixels each way copies one column of 31 cells and one row of 41.
  def test_a_column_and_a_row_a_pass_take_little_more
    more = more_than_ordinary(step: 8)

    assert_operator more, :<=, 0.045, "a scrolling view takes #{more.round(4)} of a frame more"
  end

  # A jump copies the 1,271 cells once. The library's way sends as many to the chip on every frame,
  # jumping or not, so this is its every frame's cost paid once, and the pass still takes one frame.
  def test_a_jump_every_pass_takes_one_frame
    more = more_than_ordinary(jump: true)

    assert_operator more, :<=, 0.2, "a jumping view takes #{more.round(4)} of a frame more"
  end

  def test_a_platformer_on_a_level_300_cells_wide_runs_in_a_fifth_of_a_frame
    wide = busy(TestPS1BigMapCost.platformer(300, speed: 2))
    narrow = busy(TestPS1BigMapCost.platformer(64, speed: 2))

    assert_operator wide, :<=, 0.2, "the platformer takes #{wide.round(4)} of a frame"
    assert_operator wide - narrow, :<=, 0.01, "the wide level takes #{(wide - narrow).round(4)} of a frame more"
  end

  # --- what a map takes of the console's memory ---

  # The bytes of main memory the game's values take, and the claim for a changed map's copy.
  private def memory_of(columns, rows, changed: false)
    main = built(TestPS1BigMapCost.map_game(columns, rows, changed: changed)).built.memory_areas.first
    [main.used, main.claims.find { |claim| claim.name.start_with?("the changed cells") }&.bytes]
  end

  # A map is two bytes a cell of the program, and no memory more until the game changes it: then a
  # copy of it, and a word telling which of the background's maps the copy holds.
  def test_only_a_changed_map_takes_memory_for_a_copy
    ordinary, = memory_of(64, 64)

    [[300, 64], [300, 200]].each do |columns, rows|
      unchanged, copy = memory_of(columns, rows)

      assert_nil copy
      assert_operator unchanged - ordinary, :<=, 256, "#{columns}x#{rows} takes memory unchanged"

      _, copy = memory_of(columns, rows, changed: true)

      assert_equal (columns * rows * 2) + 4, copy, "#{columns}x#{rows}"
    end
  end
end
