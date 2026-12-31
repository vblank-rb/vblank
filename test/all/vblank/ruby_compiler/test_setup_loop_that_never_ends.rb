# frozen_string_literal: true

require "test_helper"

# Setup is real Ruby, and Ruby counts a test the game works out (`row < rows`, with `rows` a `var`)
# as true. A `while` written on one in setup never ends, and each turn of it records a statement.
# The build must stop at once with the plain message a test on a game number in setup gets
# (`if score > 3`), not after a million turns.
#
# The `var` lines in this file stay: a plain number that no loop writes is a constant above the
# loop, and these cases need a number the game keeps.
class TestSetupLoopThatNeverEnds < Minitest::Test
  def test_a_setup_while_on_a_number_the_game_works_out_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("NEVERENDS", consoles: [game_console]) do
        rows = var :rows, 3
        cells = var :cells, 0
        row = var :row, 0
        while row < rows
          cells += 1
          row += 1
        end
        game_loop { wait_vblank }
      end.program(console: game_console)
    end

    assert_match(/cannot run above the game loop/, error.message)
    assert_match(/game_loop/, error.message)
  end

  # Nothing the game works out is tested here, so only the count of the lines stops the build. That
  # takes some seconds.
  def test_a_setup_loop_do_whose_break_never_comes_is_refused
    error = assert_raises(VBlank::BuildError) do
      VBlank.game("NEVERENDS", consoles: [game_console]) do
        over = false
        loop do
          wait_vblank
          break if over
        end
        game_loop { wait_vblank }
      end.program(console: game_console)
    end

    assert_match(/a loop here never ends/, error.message)
    assert_match(/write the loop inside `game_loop`/, error.message)
  end
end
