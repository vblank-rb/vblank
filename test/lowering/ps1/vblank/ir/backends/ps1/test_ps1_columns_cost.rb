# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a screen full of stretched columns costs the PlayStation, one column a pixel wide for each of
# the screen's 320, read from where Beetle PSX says the time went. It is what `draw_column_at` is
# for: the walls of a first-person view, redrawn every pass.
#
# The budget is a written one. A pass must stay a frame long, the walls must leave the processor
# most of that frame for the game that works the heights out, and the chip half its frame for what
# is drawn over the walls. A column is one shape of four corners, so the processor's part is the
# corners alone: it touches no pixel. A column the game stands right against is taller than the chip
# draws as one shape, and is cut into several, which costs more and must still fit the frame.
class TestPS1ColumnsCost < Minitest::Test
  # The processor's work for the columns. The wait for the chip to take the list is the chip's time.
  COLUMN_WORK = /\Art_(column|draw_command)/

  PICTURE = Array.new(64 * 64) { |at| %i[red green blue white][(((at % 64) / 8) + (at / 512)) % 4] }.freeze

  private def screen_of_columns(shortest)
    VBlank.game("COLUMNS COST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :wall, width: 64, height: 64, data: PICTURE
      height = var :height, 0
      game_loop do
        clear_screen :gray
        repeat(320) do |i|
          height = (i & 63) + shortest
          draw_column_at :wall, slice: i & 63, x: i, top: 120 - (height >> 1), height: height
        end
      end
    end
  end

  private def profiled(shortest)
    rom = screen_of_columns(shortest).build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 40)
  end

  private def column_share(result) = result.runtime.select { |spent| spent.routine.to_s.match?(COLUMN_WORK) }.sum(&:share)

  def test_a_screen_of_walls_leaves_most_of_the_frame
    result = profiled(180)

    assert_equal({ 1 => 40 }, result.passes_by_frames)
    assert_operator column_share(result), :<, 0.15, "the columns took #{column_share(result).round(4)} of each frame"
    assert_operator result.gpu_share, :<, 0.5, "the chip drew for #{result.gpu_share.round(4)} of each frame"
    assert_operator result.idle_share, :>, 0.6, "the processor was left #{result.idle_share.round(4)} of each frame"
  end

  def test_a_screen_of_walls_stood_against_still_keeps_a_frame_a_pass
    result = profiled(600)

    assert_equal({ 1 => 40 }, result.passes_by_frames)
    assert_operator column_share(result), :<, 0.4, "the columns took #{column_share(result).round(4)} of each frame"
    assert_operator result.gpu_share, :<, 0.5, "the chip drew for #{result.gpu_share.round(4)} of each frame"
  end
end
