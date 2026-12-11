# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place the game changes keeps one kind of value where it is a number, an Array or a String.
# Another kind is refused saying what to write. (True or false, then a number, is built:
# test_flag_then_number.rb.)
class TestKindChangesRefused < Minitest::Test
  include RubyAnswers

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
