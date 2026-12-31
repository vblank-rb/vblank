# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A status bar's cell written on the frame being drawn (`set_tile ..., now:`), for a file in the
# folder of each console that can write its video memory while it draws.
module BarCellNowTests
  include CompiledGame

  # A cell written with a `now:` the game keeps as it plays is written on each side of a test of
  # it, now where the flag holds and in the gap between frames where it does not.
  def test_a_status_bar_cell_written_with_a_flag_the_game_keeps_shows_either_way
    program = compiled_game("NOWFLAG") do
      screen :tiled
      image(:dark, "#" => :blue) { "########\n" * 8 }
      image(:light, "#" => :white) { "########\n" * 8 }
      tiles :set, "d" => :dark, "l" => :light
      bar = status_bar :bar, tiles: :set, top: 100, map: ["dddd"]
      lit = false
      game_loop do
        lit = !lit
        bar.set_tile 1, 0, "l", now: lit
      end
    end
    seen = game_player.run(program, frames: 4)

    assert_equal VBlank::Testing.shown(0x7FFF), seen.screen.pixel(12, 102)
  end

  # A tileset keyed by whole numbers: a number worked out as the game runs is the key, written now
  # or in the gap between frames, and one that is no key leaves the cell.
  def test_a_status_bar_cell_written_now_by_a_worked_out_number_shows_the_tile_of_that_key
    program = compiled_game("NOWKEYS") do
      screen :tiled
      %i[blue red white].each { |color| image(color, "#" => color) { "########\n" * 8 } }
      tiles :set, 5000 => :blue, 11 => :red, 10 => :white
      bar = status_bar :bar, tiles: :set, top: 100, map: [[5000] * 6]
      asked = table :asked, [10, 11, 5000, 1]
      at = 0
      game_loop do
        if at < 4
          bar.set_tile at, 0, asked[at], now: true
          at += 1
        end
      end
    end
    screen = game_player.run(program, frames: 8).screen
    shown = Array.new(5) { |col| screen.pixel((col * 8) + 4, 102) }

    assert_equal %i[white red blue blue blue].map { |color| VBlank::Testing.shown(VBlank::Graphics::Color.resolve(color)) }, shown
  end
end
