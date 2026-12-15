# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `reverse` of a String the game knows while it builds: the letters in the other order, worked out
# once, as `upcase` and `strip` are.
class TestReverseOfAKnownString < Minitest::Test
  include RubyAnswers

  def test_the_first_and_last_letters_of_a_reversed_word
    agrees("word.reverse", reads: %i[first_letter last_letter same], passes: 3, on: COMPILER) do
      word = "stressed"
      turned = word.reverse
      first_letter = last_letter = 0
      same = 0
      game_loop do
        first_letter = turned.ord
        last_letter = word.reverse[-1].ord
        same = 1 if word.reverse.reverse == word
      end
    end
  end
end
