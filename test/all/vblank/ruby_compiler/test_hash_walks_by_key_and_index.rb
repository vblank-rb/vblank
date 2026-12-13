# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Walks of a Hash the game wrote, by key and with an index: as Ruby does.
class TestHashWalksByKeyAndIndex < Minitest::Test
  include RubyAnswers

  def test_each_key
    agrees("each_key", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      prices = { apple: 3, pear: 5 }
      game_loop do
        n += 1
        total = 0
        prices.each_key { |name| total += prices[name] * n }
      end
    end
  end

  def test_each_value
    agrees("each_value", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      prices = { apple: 3, pear: 5 }
      game_loop do
        n += 1
        total = 0
        prices.each_value { |price| total += price * n }
      end
    end
  end

  def test_each_with_index_of_a_hash
    agrees("hash each_with_index", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      prices = { apple: 3, pear: 5 }
      game_loop do
        n += 1
        total = 0
        prices.each_with_index { |(name, price), at| total += (price * (at + 1)) + n }
      end
    end
  end

  def test_each_with_index_of_a_hash_with_one_name
    agrees("hash each_with_index pair", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      prices = { apple: 3, pear: 5 }
      game_loop do
        total = 0
        prices.each_with_index { |pair, at| total += (pair.last * (at + 1)) }
      end
    end
  end
  def test_each_key_with_an_index_counted_from_a_number
    agrees("each_key.with_index", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      prices = { apple: 3, pear: 5 }
      game_loop do
        n += 1
        total = 0
        prices.each_key.with_index(10) { |name, at| total += (prices[name] * at) + n }
      end
    end
  end

  def test_each_key_writing_a_hash_the_game_keeps
    agrees("each_key writes", reads: %i[apple pear], passes: 3, on: COMPILER) do
      apple = pear = 0
      n = 0
      prices = { apple: 3, pear: 5 }
      shown = { apple: 0, pear: 0 }
      game_loop do
        n += 1
        prices.each_key { |name| shown[name] = prices[name] + n }
        apple = shown[:apple]
        pear = shown[:pear]
      end
    end
  end
end
