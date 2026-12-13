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

  def test_a_change_to_the_compacted_copy_leaves_the_original
    agrees("copy changed", reads: %i[r s], passes: 3) do
      r = s = 0
      n = 0
      game_loop do
        n += 1
        xs = [n, n + 1]
        c = xs.compact
        c[0] = 99
        r = xs[0]
        s = c[0]
      end
    end
  end

  def test_a_change_to_the_original_leaves_the_compacted_copy
    agrees("original changed", reads: %i[r], passes: 3) do
      r = 0
      n = 0
      game_loop do
        n += 1
        xs = [n, n + 1]
        c = xs.compact
        xs[0] = 50
        r = c[0]
      end
    end
  end
end
