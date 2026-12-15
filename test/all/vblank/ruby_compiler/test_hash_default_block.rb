# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "ruby_answers_parts"

# A Hash made with a default block, `Hash.new { |h, k| h[k] = k * 2 }`, read by per-frame code
# (RubyCompiler::KnownHashes#default_block_read).
class TestHashDefaultBlock < Minitest::Test
  include RubyAnswers

  def test_a_held_key_reads_what_the_hash_holds
    agrees("default block, held literal key", reads: %i[m], passes: 3, on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = k * 2 }
      h[1] = 50
      m = 0
      game_loop { m += h[1] }
    end
  end

  def test_an_unheld_literal_key_stores_what_the_block_gives
    agrees("default block, unheld literal key, with a store", reads: %i[m], passes: 3,
           on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = k * 2 }
      m = 0
      game_loop { m += h[7] }
    end
  end

  def test_an_unheld_literal_key_gives_what_the_block_gives_without_a_store
    agrees("default block, unheld literal key, no store", reads: %i[m], passes: 3, on: COMPILER) do
      h = Hash.new { |_hash, k| k * 3 }
      m = 0
      game_loop { m += h[7] }
    end
  end

  def test_a_key_the_game_works_out_reads_held_or_block_with_a_store
    agrees("default block, worked-out key, with a store", reads: %i[m], passes: 6, on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = (k * 10) + 1 }
      h[2] = 500
      h[4] = 700
      n = m = 0
      game_loop do
        n += 1
        m = (m * 3) + h[n]
      end
    end
  end

  def test_a_key_the_game_works_out_reads_held_or_block_without_a_store
    agrees("default block, worked-out key, no store", reads: %i[m], passes: 6, on: COMPILER) do
      h = Hash.new { |_hash, k| (k * 10) + 1 }
      h[2] = 500
      h[4] = 700
      n = m = 0
      game_loop do
        n += 1
        m = (m * 3) + h[n]
      end
    end
  end

  def test_the_same_key_read_twice_gives_the_same_answer
    agrees("default block, one key read twice", reads: %i[m], passes: 5, on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = k * k }
      h[3] = 1000
      n = m = 0
      game_loop do
        n += 1
        m += h[n] * 100 + h[n]
      end
    end
  end

  def test_a_key_the_hash_holds_is_not_changed_by_the_block
    agrees("default block, held beside unheld", reads: %i[a b], passes: 3, on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = k + 1 }
      h[5] = 0
      a = b = 0
      game_loop do
        a += h[5]
        b += h[6]
      end
    end
  end

  def test_a_plain_default_value_at_a_key_the_game_works_out
    agrees("Hash.new(0) at a played key", reads: %i[m], passes: 5, on: COMPILER) do
      h = Hash.new(0)
      h[2] = 9
      n = m = 0
      game_loop do
        n += 1
        m = (m * 2) + h[n] + h[8]
      end
    end
  end

  def test_a_block_that_divides_by_a_key_of_zero_stops_where_the_read_is_reached
    stops("default block, 10 / 0 read on pass 3", /divided by 0 \(ZeroDivisionError\)/, passes: 5,
          on: COMPILER) do
      h = Hash.new { |hash, k| hash[k] = 10 / k }
      n = m = 0
      game_loop do
        n += 1
        m += h[0] if n == 3
      end
    end
  end

  REFUSED = {
    "a block that reads a name the game changes" => [
      /default block/,
      proc do
        count = 0
        h = Hash.new { |hash, k| hash[k] = k + count }
        m = 0
        game_loop { count += 1; m = h[count] }
      end
    ],
    "a block that calls a method of the game's own" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = rand(k) }; m = 0; game_loop { m += h[3] } }
    ],
    "a block with a second line" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = 1; hash[k] += k }; m = 0; game_loop { m += h[3] } }
    ],
    "a block that stores another key" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k + 1] = k }; m = 0; game_loop { m += h[3] } }
    ],
    "a block that reads the hash" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = hash.size + k }; m = 0; game_loop { m += h[3] } }
    ],
    "a block that gives a new object, read at a key the game works out" => [
      /default block/,
      proc do
        h = Hash.new { |hash, k| hash[k] = AnswerPoint.new(k, 0, 0) }
        n = m = 0
        game_loop { n = (n + 1) % 2; h[n].x += 1; m = h[n].x }
      end
    ],
    "a block that gives a new object, read at a known key" => [
      /default block/,
      proc do
        h = Hash.new { |hash, k| hash[k] = AnswerPoint.new(k, 0, 0) }
        m = 0
        game_loop { m = h[1].equal?(h[1]) ? 1 : 2 }
      end
    ],
    "a block that gives a String" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = "a" }; m = 0; game_loop { m += h[3].size } }
    ],
    "a block that reads a table" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = [1, 2][k] }; m = 0; game_loop { m += h[1] } }
    ],
    "a game that clears the hash" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = k }; m = 0; game_loop { m += h[3]; h.clear } }
    ],
    "a game that asks the size of the hash" => [
      /default block/,
      proc { h = Hash.new { |hash, k| hash[k] = k }; m = 0; game_loop { m += h[3] + h.size } }
    ],
    "a game that asks whether the hash holds a key" => [
      /default block/,
      proc do
        h = Hash.new { |hash, k| hash[k] = k }
        m = 0
        game_loop { m += h[3]; m += 1 if h.key?(4) }
      end
    ]
  }.freeze

  REFUSED.each do |name, (words, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") do
      refused(name, words, on: :compiled, &game)
    end
  end
end
