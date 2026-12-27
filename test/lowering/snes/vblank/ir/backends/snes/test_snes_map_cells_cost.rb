# frozen_string_literal: true

require "test_helper"
require "stringio"

# A layer whose map can change has a second place for it in video memory (SNES::MapPlaces), and a
# cell changed on it is queued into whichever place the map is in. That place is read as the cell is
# queued (on the console a map word goes in the blank, fullsnes, "SNES PPU Video Memory"), so it
# takes no pass any cells: the most a pass changes at 60 frames a second is what it was when each
# layer had one place, measured on this build's own games then.
class TestSNESMapCellsCost < Minitest::Test
  FRAMES = 30

  # A background of two maps of 32×32 cells, shown from its second place, that changes +cells+ of
  # them a pass and draws a number. With +counted+ the game works out each cell's column and row,
  # else they are written in the program. +sums+ rounds of other work go beside them.
  private def cells_game(cells, counted:, sums: 0)
    first, second = [3, 5].map do |seed|
      random = Random.new(seed)
      Array.new(32) { Array.new(32) { %w[r g].sample(random: random) }.join }
    end
    VBlank.game("MAP CELLS", consoles: %i[snes]) do
      screen :tiled
      %i[red green].each { |color| image(:"#{color}_tile", "#" => color) { (["#" * 8] * 8).join("\n") } }
      tiles :ground, "r" => :red_tile, "g" => :green_tile
      ground = background :ground, tiles: :ground, map: { first: first, second: second }
      pass = 0
      at = 0
      total = 0
      game_loop do
        pass += 1
        ground.show_map(:first) if pass.negative?
        if counted
          at = 0
          repeat(cells) do
            ground.set_tile at & 31, at >> 5, "r"
            at += 1
          end
        else
          cells.times { |cell| ground.set_tile cell % 32, cell / 32, "r" }
        end
        sums.times { |k| total += (pass * (k + 1)) & 255 }
        draw_number pass, 8, 8, :white
      end
    end
  end

  private def assert_full_speed(game)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    passes = rom.profile(out: StringIO.new, frames: FRAMES).passes_by_frames

    assert_equal [1], passes.keys, "a pass took more than a frame"
  end

  def test_cells_written_in_the_program_cost_a_layer_with_two_places_no_frame
    assert_full_speed(cells_game(125, counted: false))
  end

  def test_cells_the_game_works_out_cost_a_layer_with_two_places_no_frame
    assert_full_speed(cells_game(117, counted: true))
  end

  def test_cells_beside_other_work_cost_a_layer_with_two_places_no_frame
    assert_full_speed(cells_game(91, counted: true, sums: 60))
  end
end
