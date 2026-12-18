# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `next` with a value out of the block of `map`, over an Array setup made: the item that block
# gives, as in Ruby, which the game then reads as it plays.
class TestNextOutOfAMapBlock < Minitest::Test
  include RubyAnswers

  def test_next_gives_the_items_answer
    agrees("map with next", reads: %i[a b c], passes: 2) do
      items = [1, 2, 3, 4]
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        tens = items.map do |item|
          next item * 10 if item.even?

          item
        end
        a = tens[1] + n
        b = tens[2]
        c = tens.sum
      end
    end
  end
end
