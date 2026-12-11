# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `names.reverse` of an Array setup made and the game does not change is the same items the other
# way round, whatever the line does with it. Held to Ruby's answer.
class TestKnownArrayReversed < Minitest::Test
  include RubyAnswers

  def test_the_first_and_a_later_item_of_a_reversed_array
    agrees("reversed first and [1]", reads: %i[a b c], passes: 4, on: COMPILER) do
      list = [3, 9, 5]
      a = b = c = 0
      game_loop do
        a = list.reverse.first
        b = list.reverse[1]
        c = list.reverse.size
      end
    end
  end

  def test_a_reversed_array_handed_to_a_verb_of_symbols
    agrees("reversed symbols", reads: %i[a], passes: 4, on: COMPILER) do
      names = %i[low mid high]
      a = 0
      game_loop do
        a += 1 if names.reverse.first == :high
      end
    end
  end
end
