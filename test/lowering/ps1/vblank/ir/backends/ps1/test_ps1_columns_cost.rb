# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a screen full of stretched columns costs the PlayStation, one column a pixel wide for each of
# the screen's 320, read from where Beetle PSX says the time went. It is what `draw_column_at` is
# for: the walls of a first-person view, redrawn every pass.
#
# The budgets are written ones, a little over what was measured as this was written, waiting for
# the chip and all. A column is one shape of four corners, so the processor's part is the corners
# alone: it touches no pixel. A column the game stands right against is taller than the chip draws
# as one shape, and is cut to fit, which takes the processor several times as much. The pass waits
# at its end for the chip to have drawn everything, so the whole pass is the processor's work and
# then the chip's where the chip takes longer.
class TestPS1ColumnsCost < Minitest::Test
  # The processor's work for the columns, the waits for the chip left out.
  COLUMN_WORK = /\Art_(column|draw_command)/

  PICTURE = Array.new(64 * 64) { |at| %i[red green blue white][(((at % 64) / 8) + (at / 512)) % 4] }.freeze

  # The walls, heights from +shortest+ up, and then +turns+ turns of the game's own work.
  private def screen_of_columns(shortest, turns: 0, walls: true)
    VBlank.game("COLUMNS COST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :wall, width: 64, height: 64, data: PICTURE
      height = var :height, 0
      total = var :total, 0
      game_loop do
        clear_screen :gray
        repeat(320) do |i|
          height = (i & 63) + shortest
          draw_column_at :wall, slice: i & 63, x: i, top: 120 - (height >> 1), height: height if walls
        end
        repeat(turns) { total += 3 } if turns > 0
      end
    end
  end

  private def profiled(game)
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 40)
  end

  private def column_share(result) = result.runtime.select { |spent| spent.routine.to_s.match?(COLUMN_WORK) }.sum(&:share)

  # A frame a pass, the processor busy for no more than +busy+ of it, waiting for the chip
  # included, +columns+ of that on the columns themselves, and the chip drawing for no more than
  # half.
  private def assert_walls_cost(shortest, busy:, columns:)
    result = profiled(screen_of_columns(shortest))

    assert_equal({ 1 => 40 }, result.passes_by_frames)
    assert_operator 1 - result.idle_share, :<, busy, "the pass took #{(1 - result.idle_share).round(4)} of each frame"
    assert_operator column_share(result), :<, columns, "the columns took #{column_share(result).round(4)} of each frame"
    assert_operator result.gpu_share, :<, 0.5, "the chip drew for #{result.gpu_share.round(4)} of each frame"
  end

  def test_a_screen_of_walls_leaves_most_of_the_frame = assert_walls_cost(180, busy: 0.36, columns: 0.11)

  def test_a_screen_of_walls_taller_than_the_screen_leaves_half_the_frame = assert_walls_cost(440, busy: 0.51, columns: 0.12)

  def test_a_screen_of_walls_stood_against_still_keeps_a_frame_a_pass = assert_walls_cost(600, busy: 0.44, columns: 0.37)

  # The turns of the loop of the game's own that take about +share+ of a frame: how long a turn
  # takes is the lowering's, so it is measured here.
  private def turns_taking(share)
    turns = 20_000
    alone = profiled(screen_of_columns(0, turns: turns, walls: false))
    (turns * share / (1 - alone.idle_share)).round
  end

  # The list of drawing commands holds the frame's columns, so the processor does not stand waiting
  # for room in it while the chip draws them: the work after the walls goes on meanwhile. Waiting,
  # this pass takes two frames.
  def test_the_games_work_after_the_walls_goes_on_while_the_chip_draws_them
    result = profiled(screen_of_columns(440, turns: turns_taking(0.65)))

    assert_equal({ 1 => 40 }, result.passes_by_frames)
  end
end
