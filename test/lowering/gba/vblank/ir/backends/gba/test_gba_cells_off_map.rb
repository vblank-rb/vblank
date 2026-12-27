# frozen_string_literal: true

require "test_helper"

# A cell written outside a background's map is left alone. A map smaller than the screen sits in a
# grid of empty cells, which the screen shows, so the cartridge must stop at the map and not at
# the grid. The cartridge's picture is held to the interpreter's.
class TestGBACellsOffMap < Minitest::Test
  include EmulatorSupport

  GBA = VBlank::IR::Backends::GBA
  Reference = VBlank::IR::Backends::Reference

  SMALL = (["." * 6] * 4).join("\n")

  def setup
    require_emulator!
  end

  def test_a_cell_off_a_small_map_is_left_alone_wherever_the_line_names_it
    assert_same_screen(game do |room, away|
      room.set_tile 7, 5, "#"                       # written in the line
      room.set_tile away + 8, away + 1, "#"         # worked out
      room.set_tile away + 2, away + 9, %w[. # g][away + 1] # the tile worked out too
      room.fill_tiles 4, 2, 5, 5, "g"               # a block across the map's corner
      room.set_tile away, away, "#"                 # and one on the map
    end)
  end

  # A game that writes cells on its fourth pass. +away+ is nought, in a number the game keeps.
  private def game(&write)
    VBlank.game("OFFMAP", consoles: [:gba]) do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:floor, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:grass, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :wall, "." => :floor, "g" => :grass
      room = background :room, tiles: :set, map: SMALL
      t = 0
      away = -1
      game_loop do
        away += 1 if pressed(:a) # a write, so that away is a number the game keeps
        away = 0 if t == 1
        t += 1
        write.call(room, away) if t == 4
      end
    end.program(console: :gba)
  end

  private def assert_same_screen(program)
    shown, model = [GBA::CheckedRun.new, Reference.new].map do |run|
      screen = run.run(program, frames: 8).screen
      (0...160).map { |y| (0...240).map { |x| screen.pixel(x, y) } }
    end
    differing = 160.times.sum { |y| 240.times.count { |x| shown[y][x] != model[y][x] } }

    assert_equal 0, differing, "pixels of the cartridge's screen that differ from the interpreter's"
  end
end
