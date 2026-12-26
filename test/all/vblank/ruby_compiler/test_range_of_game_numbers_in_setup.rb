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

  # Ruby walks and searches a Range by comparing its ends, and above the loop a game number has no
  # value to compare: each of these built, and answered as if the number were equal to the other.

  def test_walking_a_range_to_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      n = 0
      repeat(1) { x += 2 }
      (0..x).each { n += 1 }
      game_loop { halt }
    end
  end

  def test_walking_a_range_from_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      n = 0
      repeat(1) { x += 2 }
      (x..5).each { n += 1 }
      game_loop { halt }
    end
  end

  def test_a_for_over_a_range_to_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      n = 0
      repeat(1) { x += 2 }
      for _ in 0...x
        n += 1
      end
      game_loop { halt }
    end
  end

  def test_the_sum_of_a_range_to_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      repeat(1) { x += 2 }
      n = (0..x).sum
      game_loop { halt }
    end
  end

  def test_a_search_of_a_range_to_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      n = 0
      repeat(1) { x += 2 }
      n = 1 if (0..x).include?(7)
      game_loop { halt }
    end
  end

  def test_a_when_of_a_range_to_a_game_number_above_the_loop
    refused_above_the_loop("A Range with an end that the game works out") do
      screen :bitmap
      x = 1
      n = 0
      repeat(1) { x += 2 }
      case 7
      when 0..x then n = 1
      end
      game_loop { halt }
    end
  end

  # In the loop the number of turns is worked out as the game plays.
  def test_walking_and_searching_a_range_to_a_game_number_in_the_loop
    game = VBlank.game("RANGEPLAY", consoles: [game_console]) do
      screen :bitmap
      x = var :x, 3 # var: the end must be a game number
      turns = 0
      inside = 0
      game_loop do
        turns = 0
        (0..x).each { turns += 1 }
        inside = 1
        inside = 0 if (0..x).include?(7)
        halt
      end
    end

    run = game_player.run(game.program, frames: 3)

    assert_equal [4, 1], [run[:turns], run[:inside]]
  end

  private def refused_above_the_loop(phrase, &block)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("RANGENO", consoles: [game_console], &block).program
    end

    assert_includes error.message, phrase
    assert_match(/test_range_of_game_numbers_in_setup\.rb:\d+/, error.message)
  end
end
