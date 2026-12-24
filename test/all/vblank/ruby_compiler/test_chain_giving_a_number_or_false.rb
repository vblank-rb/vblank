# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `a && b` where `b` is a number and `a` is false on some passes: a number or false kept in a
# name, held to Ruby's answer each pass. The last case reads an item of a list (not Ruby), so it
# asserts the answer Ruby gives for the same code.
class TestChainGivingANumberOrFalse < Minitest::Test
  include RubyAnswers

  def test_and_number
    agrees("x = k < 2 && n", reads: %i[seen], passes: 4, on: COMPILER) do
      k = 0
      n = 5
      seen = 0
      game_loop do
        k += 1
        x = k < 2 && n
        seen += x ? 1 : 2
      end
    end
  end

  def test_ternary_mixed
    agrees("x = k < 2 ? n : false", reads: %i[seen], passes: 4, on: COMPILER) do
      k = 0
      n = 5
      seen = 0
      game_loop do
        k += 1
        n += 1
        x = k < 2 ? n : false
        seen += x ? 1 : 2
      end
    end
  end

  def test_and_number_played
    agrees("x = k < 2 && n played", reads: %i[seen], passes: 4, on: COMPILER) do
      k = 0
      n = 5
      seen = 0
      game_loop do
        k += 1
        n += 1
        x = k < 2 && n
        seen += x ? 1 : 2
      end
    end
  end

  # Ruby gives 6 with i = 9 (false is falsy, 2 a pass) and 3 with i = 0 (the item 3 is truthy).
  def test_a_number_given_by_the_right_side_is_kept_as_ruby_gives_it
    [[9, 6], [0, 3]].each do |start, total|
      player = played_game(3) do
        things = list :things, capacity: 4, full_of: 3
        i = start
        seen = 0
        game_loop do
          x = i < 4 && things[i]
          seen += x ? 1 : 2
          i += 1 if pressed(:a) # a write, so that i is a number the game keeps
        end
      end

      assert_equal total, player[:seen], "i = #{start}"
    end
  end
end
