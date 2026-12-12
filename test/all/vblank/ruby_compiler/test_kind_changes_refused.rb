# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place the game changes keeps one kind of value where it is a Hash or an Array. Another kind
# is refused saying what to write. (True or false, then a number, and nil beside them, is built
# in a local, a field and an Array item: test_flag_then_number.rb. A String picked from Strings
# known while building is built in a local: test_string_picks.rb.)
class TestKindChangesRefused < Minitest::Test
  include RubyAnswers

  def test_a_string_the_game_works_out_given_to_a_picked_string_is_refused
    refused("label = text with a number under a test", /holds a String, then is given text the game works out/) do
      screen :bitmap
      hp = 3
      label = "OK"
      game_loop do
        hp -= 1
        label = "HP #{hp}" if hp < 2
      end
    end
  end

  def test_a_number_given_to_a_picked_string_is_refused
    refused("label = hp after label = \"OK\"", /holds a String, then is given whole numbers/) do
      screen :bitmap
      hp = 3
      label = "OK"
      game_loop do
        hp -= 1
        label = hp if hp < 2
      end
    end
  end
end
