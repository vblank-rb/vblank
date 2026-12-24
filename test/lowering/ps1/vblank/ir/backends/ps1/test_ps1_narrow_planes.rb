# frozen_string_literal: true

require "test_helper"

# A background narrower than the screen's 320 pixels is given empty cells to a field 512 wide
# (Builder::Tiled), so it shows once. Its plane in video memory is still one page across, which the
# runtime brings round at 512 and leaves empty past the page. Video memory holds four such planes;
# a plane two pages wide would leave room for two. Each game is held to the interpreter's picture
# pass for pass (PS1::CheckedRun).
class TestPS1NarrowPlanes < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # A band of wall 30 cells wide at row +row+ of its map.
  def self.band(row) = [*Array.new(row, " " * 30), "#{'#' * 28}  "]

  def test_four_narrow_backgrounds_show_at_once_each_once
    test = self.class
    game = VBlank.game("FOUR BANDS", consoles: %i[ps1]) do
      screen :tiled
      image(:wall, "#" => :gray) { Array.new(8, "########").join("\n") }
      tiles :stone, "#" => :wall
      4.times { |band| background :"band#{band}", tiles: :stone, map: test.band(4 * band) }
      game_loop {}
    end
    run = PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 4)

    4.times do |band|
      y = (32 * band) + 4
      refute_equal 0, run.screen.pixel(100, y), "band #{band}"
      (224...320).each { |x| assert_equal 0, run.screen.pixel(x, y), "empty at (#{x}, #{y})" }
    end
  end

  # A background of more colours than a table holds is kept at a colour to a place, four times as
  # wide in video memory, so what lies beside its page there is another background's plane.
  def test_a_narrow_background_of_many_colors_reads_nothing_past_its_page
    # Five tiles of 64 colors each, a letter to a pixel.
    letters = [*"A".."Z", *"a".."z", *"0".."9", "+", "="]
    palettes = Ractor.make_shareable(Array.new(5) do |tile|
      letters.each_with_index.to_h { |letter, at| [letter, VBlank::Graphics::Color.rgb(at % 32, (at / 32) + (2 * tile), 9)] }
    end)
    pixels = Ractor.make_shareable(letters.each_slice(8).map(&:join).join("\n"))
    game = VBlank.game("MANY COLORS", consoles: %i[ps1]) do
      screen :tiled
      image(:wall, "#" => :white) { Array.new(8, "########").join("\n") }
      tiles :stone, "#" => :wall
      palettes.each_with_index { |palette, tile| image(:"shade#{tile}", palette) { pixels } }
      tiles :shades, ["a", "b", "c", "d", "e"].each_with_index.to_h { |key, tile| [key, :"shade#{tile}"] }
      background :marks, tiles: :stone, map: Array.new(20, ("#" * 8) + (" " * 22))
      background :middle, tiles: :stone, map: [" " * 30]
      background :shaded, tiles: :shades, map: ["abcde" * 6]
      game_loop {}
    end
    run = PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 4)

    refute_equal 0, run.screen.pixel(100, 4)
    (256...320).each { |x| assert_equal 0, run.screen.pixel(x, 4), "empty at (#{x}, 4)" }
  end

  # Each background goes round at a pace of its own, past the page its plane fills and back into
  # it, with a cell changed at each end of its map. The last is see-through, which its plane is
  # drawn by another way.
  def test_four_narrow_backgrounds_scrolled_round_show_what_the_interpreter_shows
    test = self.class
    game = VBlank.game("BANDS ROUND", consoles: %i[ps1]) do
      screen :tiled
      image(:wall, "#" => :gray) { Array.new(8, "########").join("\n") }
      tiles :stone, "#" => :wall
      first = background :first, tiles: :stone, map: test.band(0)
      second = background :second, tiles: :stone, map: test.band(8)
      third = background :third, tiles: :stone, map: test.band(16)
      layers :glass
      fourth = nil
      layer(:glass, transparency: 50) { fourth = background :fourth, tiles: :stone, map: test.band(24) }
      passes = 0
      game_loop do
        passes += 1
        first.scroll_by 16, 0
        second.scroll_by(-20, 0)
        third.scroll_by 7, 3
        fourth.scroll_by 33, -1
        first.set_tile 29, 1, "#"
        second.set_tile 0, 9, "#"
        third.set_tile passes.clamp(0, 31), 18, "#"
        fourth.set_tile passes, 23, "#"
      end
    end
    run = PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 40)

    assert_operator run[:passes], :>, 30
  end
end
