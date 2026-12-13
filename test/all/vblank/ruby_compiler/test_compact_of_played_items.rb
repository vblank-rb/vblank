# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `[a, b, c].compact` of numbers the game works out: none of them is nil, so the Array is the same
# Array.
class TestCompactOfPlayedItems < Minitest::Test
  include RubyAnswers

  def test_compact_of_numbers_the_game_works_out_keeps_them_all
    agrees("compact of worked out numbers", reads: %i[total count], passes: 3) do
      a = b = 0
      total = count = 0
      game_loop do
        a += 1
        b += 2
        items = [a, b, a + b].compact
        total = items.sum
        count = items.size
      end
    end
  end
end
