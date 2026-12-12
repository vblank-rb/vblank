# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods keep the keywords it is given, `**amounts`, as a Hash.
class AnswerPlayedKeywordsPart
  def initialize = @held = 0

  def sum_of(**amounts)
    total = 0
    amounts.each_value { |amount| total += amount }
    total
  end

  def keep(**amounts)
    amounts[:extra] = 3
    @held += amounts[:a] + amounts[:extra]
    @held
  end
end

# A Hash literal or a `**rest` that holds numbers the game works out: Ruby copies each number as the
# Hash is made, so it keeps the number it had then.
class TestHashHoldingNumbersTheGameWorksOut < Minitest::Test
  include RubyAnswers

  def test_a_literal_keeps_the_numbers_it_was_made_with
    agrees("h = { a: m, b: 1 }, then m += 1", reads: %i[x y], passes: 4) do
      m = x = y = 0
      game_loop do
        h = { a: m, b: 1 }
        m += 3
        x = h[:a]
        y += h[:b] + h[:a]
      end
    end
  end

  def test_a_literal_with_numbers_the_game_works_out_is_changed
    agrees("h = { a: m }, h[:a] += 5", reads: %i[x y], passes: 4) do
      m = x = y = 0
      game_loop do
        m += 2
        h = { a: m, b: m * 2 }
        h[:a] += 5
        x = h[:a] + h[:b]
        y = m
      end
    end
  end

  def test_a_splat_of_a_hash_in_a_literal
    agrees("{ **base, a: m }", reads: %i[x y], passes: 4) do
      base = { a: 1, b: 2 }
      m = x = y = 0
      game_loop do
        m += 1
        h = { **base, a: m, c: m * 3 }
        base[:b] += 1
        x = h[:a] + h[:b] + h[:c]
        y = h.size
      end
    end
  end

  def test_keyword_rest_given_numbers_the_game_works_out
    agrees("f(a: n, b: 2) with **amounts", reads: %i[x y], passes: 4) do
      part = AnswerPlayedKeywordsPart.new
      n = x = y = 0
      game_loop do
        n += 1
        x = part.sum_of(a: n, b: 2)
        y = part.keep(a: n)
      end
    end
  end
end
