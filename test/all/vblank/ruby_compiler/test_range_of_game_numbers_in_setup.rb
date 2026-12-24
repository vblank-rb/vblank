# frozen_string_literal: true

require "test_helper"

# A Range written in setup with a number the game works out as an end (`0..span`) is a pair of
# ends, and Ruby asks the end `<=>` to make it. That one question is answered; a sort, a max or a
# `<=>` of the game's own on such a number is refused in the compiler's words.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestRangeOfGameNumbersInSetup < Minitest::Test
  def test_a_literal_range_with_a_game_number_end_builds
    game = VBlank.game("RANGEOK", consoles: [game_console]) do
      screen :bitmap
      span = var :span, 3 # var: a plain number is a constant above the loop, and the end must be a game number
      reach = 0..span
      far = 0
      game_loop do
        far = 1 if reach.is_a?(Range)
        halt
      end
    end

    assert_equal 1, game_player.run(game.program, frames: 3)[:far]
  end

  def test_a_comparison_of_game_numbers_in_setup_is_refused_by_the_compiler
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("RANGENO", consoles: [game_console]) do
        screen :bitmap
        a = var :a, 3
        b = var :b, 4
        order = a <=> b
        game_loop { halt }
      end.program
    end

    assert_match(/compares two numbers/, error.message)
  end
end
