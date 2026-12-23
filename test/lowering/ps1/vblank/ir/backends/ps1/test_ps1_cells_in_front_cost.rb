# frozen_string_literal: true

require "test_helper"
require "stringio"
require "pack_cells_in_front_tests"

# What drawing the cells in front of the sprites costs a PlayStation pass, read from where Beetle
# PSX says the time went. The graphics chip has no priority bit and keeps no depth: what it is sent
# later is drawn over what it was sent before, so the runtime sends the marked cells again after
# the sprites, a textured rectangle for each run of cells side by side (Runtime::Tiles'
# rt_marked_cells_draw). Forty cells are the cost's measure, side by side in ten runs and each
# standing apart, which is a command for every cell.
#
# The budgets are shares of the time of a frame. No retail game's routine is measured here: they are
# set from what this takes, a few tens of cycles a row of the screen to find the cells and a few
# hundred a run of them to draw, which leaves the frame to the game.
#
# The routine that puts a command in the list (rt_draw_command_*) is every caller's, and the profile
# does not tell them apart. So its time for the cells is what it takes beyond the same game with no
# marked cell on the screen, which sends every other command the same.
class TestPS1CellsInFrontCost < Minitest::Test
  include PackCellsInFrontFieldGames

  MAP_SIDE = 64
  # Where the cells side by side are, in cells, as [column, row] of each block's top left: five
  # blocks of four cells across and two down, ten runs, all on the screen's 40 by 30.
  BLOCKS = [[4, 3], [16, 8], [28, 12], [8, 20], [24, 25]].freeze
  BLOCK_CELLS = [4, 2].freeze
  # Where the cells standing apart are: five to a row, eight rows, none beside another.
  APART_COLUMNS = [6, 13, 20, 27, 34].freeze
  APART_ROWS = [4, 7, 10, 13, 16, 19, 22, 25].freeze
  # How many rows down the cells are moved to leave none of them on the screen.
  OFF_SCREEN_ROWS = 32
  CELLS_ROUTINES = /\Art_marked_cells/
  COMMAND_ROUTINES = /\Art_draw_command/
  FRAMES = 20

  # The shares of each frame a game takes in the routines that draw the marked cells, and in the
  # routine that puts commands in the list for every caller.
  Shares = Data.define(:cells, :commands)

  VBlank::Testing::InRactors.share_constants(self)

  def test_forty_marked_cells_in_ten_runs_cost_under_an_eightieth_of_a_frame
    share = drawing_share(blocks(0), blocks(OFF_SCREEN_ROWS))

    assert_operator share, :<, 0.0125, "drawing forty marked cells in ten runs took #{share.round(5)} of each frame"
  end

  def test_forty_marked_cells_standing_apart_cost_under_a_fortieth_of_a_frame
    share = drawing_share(apart(0), apart(OFF_SCREEN_ROWS))

    assert_operator share, :<, 0.025, "drawing forty marked cells standing apart took #{share.round(5)} of each frame"
  end

  def test_a_screen_with_no_marked_cell_on_it_costs_under_a_five_hundredth_of_a_frame
    share = shares(blocks(OFF_SCREEN_ROWS)).cells

    assert_operator share, :<, 0.002, "walking a screen with no marked cell took #{share.round(5)} of each frame"
  end

  # A map of +MAP_SIDE+ cells each way whose blocks of marked cells are +down+ rows below BLOCKS.
  private def blocks(down)
    across, high = BLOCK_CELLS
    spots = BLOCKS.flat_map do |column, row|
      (0...high).flat_map { |r| (0...across).map { |c| [column + c, row + r] } }
    end
    marked_map(spots, down)
  end

  # A map of +MAP_SIDE+ cells each way with a marked cell at each of APART_COLUMNS of each of
  # APART_ROWS, +down+ rows lower.
  private def apart(down) = marked_map(APART_COLUMNS.product(APART_ROWS), down)

  private def marked_map(spots, down)
    cells = Array.new(MAP_SIDE * MAP_SIDE) { [1, false] }
    spots.each { |column, row| cells[((row + down) * MAP_SIDE) + column] = [2, true] }
    cells
  end

  # The share of each frame drawing the marked cells of +cells+ takes, the commands' time with it:
  # what the command routine takes beyond the same game over +none+, whose cells are off the screen.
  private def drawing_share(cells, none)
    marked = shares(cells)
    marked.cells + marked.commands - shares(none).commands
  end

  # The Shares of a view over +cells+ that scrolls a pixel each way a pass, eight sprites on it.
  private def shares(cells)
    Dir.mktmpdir do |folder|
      from = field_original(folder, [cells])
      length = cells.length
      game = VBlank.game("CELLS COST", consoles: %i[ps1]) do
        screen :tiled
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
          slots.colors :palette, at: COLORS_AT, count: 32
          slots.numbers :map, at: FIELD_MAPS_AT, count: length, width: :half, signed: false
        end
        world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: MAP_SIDE,
                                   cells_in_front: true
        image(:ball, "#" => :white) { Array.new(16, "#" * 16).join("\n") }
        8.times { |i| sprite :ball, at: [(i * 37) % 300, (i * 23) % 220] }
        game_loop { world.scroll_by 1, 1 }
      end
      rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
      result = rom.profile(out: StringIO.new, frames: FRAMES)

      assert_equal({ 1 => FRAMES }, result.passes_by_frames)
      taken = ->(routines) { result.runtime.select { |spent| spent.routine.to_s.match?(routines) }.sum(&:share) }
      Shares.new(cells: taken.call(CELLS_ROUTINES), commands: taken.call(COMMAND_ROUTINES))
    end
  end
end
