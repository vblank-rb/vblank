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
end
