# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place the game changes keeps one kind of value. Another kind is refused saying what to write,
# and a Symbol made from a number the game works out is refused the same way.
class TestKindChangesRefused < Minitest::Test
  include RubyAnswers

  def test_a_flag_given_a_number_says_to_compare_it
    refused("alive = hp", /A place that holds true or false, then is given whole numbers \(another kind\), cannot run.*alive = hp > 0/m) do
      screen :bitmap
      alive = true
      hp = 3
      game_loop do
        hp -= 1
        alive = hp
      end
    end
  end

  def test_an_array_of_numbers_given_a_test_says_to_write_a_number
    refused("answers[0] = hp == 1", /An Array that holds whole numbers, then is given true or false, cannot run.*test \? 1 : 0/m) do
      screen :bitmap
      answers = [0, 0]
      hp = 3
      game_loop do
        hp -= 1
        answers[0] = hp == 1
      end
    end
  end

  def test_a_symbol_made_from_a_game_number_says_to_use_a_case
    refused("call :\"level\#{level}\"", /A Symbol with an Integer the game works out in it cannot run.*`case`/m) do
      screen :bitmap
      level = 1
      func(:level1) { clear_screen :blue }
      func(:level2) { clear_screen :green }
      game_loop do
        level = 3 - level
        call :"level#{level}"
      end
    end
  end

  def test_a_string_the_game_changes_says_to_keep_a_number
    refused("label = \"LOW\" if hp < 2", /A place that holds a String and that the game changes cannot run.*keep a number and pick/m) do
      screen :bitmap
      hp = 3
      label = "OK"
      game_loop do
        hp -= 1
        label = "LOW" if hp < 2
      end
    end
  end
end
