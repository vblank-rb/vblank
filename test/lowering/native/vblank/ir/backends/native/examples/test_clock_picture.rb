# frozen_string_literal: true

require "test_helper"
require "named_console_runs"
ShareableConstants.require_file(VBlank.root.join("examples/clock").to_s)

# examples/clock.rb built for the desktop shows the interpreter's picture pixel for pixel, frame
# by frame, with the windowless program's clock started at the same moment as the interpreter's:
# two seconds before a new year, so the face is repainted twice and the second time every line
# of it changes.
#
# It plays through the native lowering's checked run rather than the recorded-run helpers its
# neighbours use, because those cannot start a clock. That run compares the same things with the
# interpreter on every frame: the variables, the picture, the sound and the sprites. The game is
# built for the Advance on every run, as its neighbours' are (NamedConsoleRuns).
class TestClockPicture < Minitest::Test
  def test_clock_matches_the_interpreter_into_a_new_year
    run = NamedConsoleRuns::Native.new.clock_at(Time.new(2026, 12, 31, 23, 59, 58))
    run.run(ClockFace.program, frames: 130)

    assert_equal 0, run[:shown_here], "the face last painted the first second of the new year"
    # A game with no clock reads nought seconds too, so the year has to be on the screen.
    assert_equal ClockFace.blown_up("7", ClockFace::SMALL).fetch("7"), inked_cell(run, year_digit: 3),
                 "the last figure of the year is 2027's"
  end

  # The character cell of one figure of the year on the face, as rows of 1 for ink.
  private def inked_cell(run, year_digit:)
    glyph = ClockFace.blown_up("7", ClockFace::SMALL).fetch("7")
    left = ClockFace.centered(10, ClockFace::SMALL) + (year_digit * ClockFace::LETTERS.cell_w * ClockFace::SMALL)
    background = run.screen.pixel(0, 0)
    glyph.each_with_index.map do |row, y|
      row.each_index.map { |x| run.screen.pixel(left + x, ClockFace::DATE_ROW + y) == background ? 0 : 1 }
    end
  end
end
