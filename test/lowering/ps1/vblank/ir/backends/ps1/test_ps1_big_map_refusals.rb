# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_big_maps"
require "stringio"

# What the PlayStation build refuses of a map bigger than a plane, in words that say why.
class TestPS1BigMapRefusals < Minitest::Test
  include BigMapsGames

  # What a build of +block+ refuses with: the error and the findings printed before it.
  private def refusal_of(&block)
    printed = StringIO.new
    error = assert_raises(StandardError) do
      VBlank.game("BIGNO", consoles: %i[ps1], &block).build_rom(console: :ps1, out: printed, err: printed, profile: false)
    end
    printed.string + error.message
  end

  def test_a_map_of_more_than_8192_cells_across_is_refused
    test = self
    words = refusal_of do
      screen :tiled
      test.tileset(self)
      background :ground, tiles: :ground, map: ["r" * 8193] * 4
      game_loop {}
    end

    assert_match(/8192 cells/, words)
  end

  def test_maps_bigger_than_the_console_memory_are_refused
    test = self
    words = refusal_of do
      screen :tiled
      test.tileset(self)
      background :ground, tiles: :ground, map: ["r" * 2000] * 1000
      game_loop {}
    end

    assert_match(/memory/, words)
    assert_match(/smaller maps/, words)
  end

  def test_two_maps_of_64_cells_each_way_and_a_big_one_are_refused_for_video_memory
    test = self
    words = refusal_of do
      screen :tiled
      test.tileset(self)
      2.times { |i| background :"square#{i}", tiles: :ground, map: ["r" * 64] * 64 }
      background :ground, tiles: :ground, map: ["r" * 100] * 4
      game_loop {}
    end

    assert_match(/video memory/, words)
  end

  def test_a_big_map_held_above_a_row_is_refused
    test = self
    words = refusal_of do
      screen :tiled
      test.tileset(self)
      background :ground, tiles: :ground, map: test.scrambled(100, 90), above_row: 48
      game_loop {}
    end

    assert_match(/above_row/, words)
  end

  def test_a_big_map_held_to_a_box_is_refused
    test = self
    words = refusal_of do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(100, 90)
      game_loop { ground.show_only_inside 20, 20, 150, 90 }
    end

    assert_match(/box|show_only_inside/, words)
  end
end
