# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Loop forms the console does not run are refused saying what to write: `for` over an Array the game
# keeps, a `step` the game works out, a block on a Range that ends at a game number, `next` on an
# Enumerator, and a value given by `break`.
class TestLoopFormsRefused < Minitest::Test
  include RubyAnswers

  def test_for_over_an_array_the_game_keeps_says_to_use_each
    refused("for m in marks", /`for` over an Array cannot run.*`each`/m) do
      screen :bitmap
      marks = Array.new(capacity: 4)
      total = 0
      game_loop do
        marks << 1 if marks.size < 4
        for m in marks do total += m end
      end
    end
  end

  def test_a_step_the_game_works_out_says_to_write_a_number
    refused("0.step(10, by)", /A step the game works out cannot run.*0\.step\(n, 2\)/m) do
      screen :bitmap
      by = 1
      total = 0
      game_loop do
        by += 1
        0.step(10, by) { |i| total += i }
      end
    end
  end

  def test_map_of_a_range_that_ends_at_a_game_number_says_to_use_each
    refused("(0...n).map", /`map` of a Range that ends at a number the game works out cannot run.*each/m) do
      screen :bitmap
      n = 3
      total = 0
      game_loop do
        n += 1
        (0...n).map { |i| total += i }
      end
    end
  end

  def test_next_on_an_enumerator_in_a_loop_the_game_runs_says_to_use_an_array
    refused("steps.next", /`next` on Enumerator cannot run.*Array the game keeps/m) do
      screen :bitmap
      hp = 3
      total = 0
      steps = [1, 2, 3].each
      game_loop do
        hp -= 1
        loop do
          break if hp > 1
          total += steps.next
        end
      end
    end
  end

  def test_break_with_a_value_out_of_a_while_says_to_set_a_variable
    refused("found = while ... break 5 end", /`break` with a value out of a `while` the game runs cannot run.*set a variable/m) do
      screen :bitmap
      at = 0
      found = 0
      game_loop do
        at = 0
        found = while at < 10
          at += 1
          break 5 if at > 3
        end
      end
    end
  end
end
