# frozen_string_literal: true

require "test_helper"
require "differential"
require "stringio"
require "all/vblank/builder/test_big_maps"

# Backgrounds of 64 cells each way, the most that is held whole, two of them at once. Their maps'
# pictures are kept in video memory as wide as their texels, which is how two go side by side there.
class TestFullGridBackgroundsOnThePlayStation < Minitest::Test
  include Differential
  include BigMapsGames

  # Two 64 by 64 backgrounds, the one in front with holes, each scrolled its own way past the far
  # edge, and a cell of each changed at its far corner.
  private def two_grids(colors)
    test = self
    proc do
      screen :tiled
      colors == :few_colors ? test.tileset(self) : test.many_colors_tileset(self)
      back = background :back, tiles: :ground, map: test.scrambled(64, 64)
      front = background :front, tiles: :ground, map: test.scrambled(64, 64, seed: 11, holes: true)
      x = 0
      half = 0
      game_loop do
        x += 9
        half += 4
        back.scroll_to x, half
        front.scroll_to 600 - x, x
        back.set_tile 63, 63, "r"
        front.set_tile 0, 63, "g"
      end
    end
  end

  # The same letters as #tileset, each tile drawn in eight colours of its own: more than the 15 a
  # table of 4 bits a texel holds.
  def many_colors_tileset(builder)
    keys = KEYS
    builder.instance_eval do
      keys.each_with_index do |key, number|
        colors = Array.new(8) { |i| rgb((number * 7) % 32, (i * 4) % 32, (number + i) % 32) }
        art = Array.new(8) { |row| (0...8).map { |column| "abcdefgh"[(row + column) % 8] }.join }
        image(:"tile_#{key}", "abcdefgh".chars.zip(colors).to_h) { art.join("\n") }
      end
      tiles :ground, keys.to_h { |key| [key, :"tile_#{key}"] }
    end
  end

  # What a PlayStation build of the game +block+ writes: what it printed, and the error where it
  # stopped.
  private def build_words(&block)
    printed = StringIO.new
    game = VBlank.game("GRIDS", consoles: %i[ps1], &block)
    game.build_rom(console: :ps1, out: printed, err: printed, profile: false)
    printed.string
  rescue StandardError => e
    printed.string + e.message
  end

  def test_two_full_grids_are_built
    refute_match(/video memory/, build_words(&two_grids(:few_colors)))
    refute_match(/video memory/, build_words(&two_grids(:many_colors)))
  end

  def test_two_full_grids_scroll_past_their_far_edges
    assert_backends_agree(compiled_program(&two_grids(:few_colors)), frames: 70, name: "GRIDS4")
  end

  def test_two_full_grids_of_many_colors_scroll_past_their_far_edges
    assert_backends_agree(compiled_program(&two_grids(:many_colors)), frames: 70, name: "GRIDS8")
  end

  def test_three_full_grids_are_more_than_video_memory_holds
    test = self
    words = build_words do
      screen :tiled
      test.tileset(self)
      3.times { |i| background :"grid#{i}", tiles: :ground, map: ["r" * 64] * 64 }
      game_loop {}
    end

    assert_match(/video memory/, words)
    assert_match(/make a map smaller/, words)
  end
end
