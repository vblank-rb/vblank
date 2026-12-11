# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Hash a literal makes in per-frame code and the game then writes: Ruby makes it again each time
# the line runs, and each of its items is a variable that the literal sets again.
class TestHashMadeEachPass < Minitest::Test
  include RubyAnswers

  def test_items_added_to_in_the_pass_start_again_each_pass
    agrees("h = { a: 0, b: 1 }, then h[:a] += n", reads: %i[m total], passes: 4) do
      m = total = n = 0
      game_loop do
        n += 1
        h = { a: 0, b: 1 }
        h[:a] += n
        h[:b] += h[:a]
        m = h[:b]
        total += h[:a] + h[:b]
      end
    end
  end

  def test_written_in_a_routine_called_twice
    agrees("a Hash made in a func, called twice", reads: %i[m total], passes: 3) do
      m = total = n = 0
      count = lambda do |step|
        h = { a: 1, b: 2 }
        h[:a] += step
        h[:a] + h[:b]
      end
      game_loop do
        n += 1
        m = count.call(n)
        total += count.call(m)
      end
    end
  end

  def test_a_name_for_one_of_two_hashes_is_refused
    refused("a Hash made on both sides of a test", /A place that holds a Hash and that the game changes/) do
      m = n = 0
      game_loop do
        n += 1
        if n.odd?
          h = { a: 1 }
          h[:a] += n
        else
          h = { a: 10 }
          h[:a] -= n
        end
        m += h[:a]
      end
    end
  end

  def test_values_of_a_hash_written_in_the_pass
    agrees("h.values.sum after h[:a] += n", reads: %i[m], passes: 3) do
      m = n = 0
      game_loop do
        n += 1
        h = { a: 1, b: 2 }
        h[:a] += n
        m = h.values.sum
      end
    end
  end

  def test_names_in_a_hash_written_in_the_pass
    agrees("h[:s] set to a name under a test", reads: %i[m], passes: 4) do
      m = n = 0
      game_loop do
        n += 1
        h = { s: :low, v: 1 }
        h[:s] = :high if n > 2
        m += 1 if h[:s] == :high
        m += h[:v]
      end
    end
  end

  def test_a_key_added_is_refused
    refused("h[:z] = n on a Hash made in the pass", /A key added to a Hash/) do
      m = n = 0
      game_loop do
        n += 1
        h = { a: 1 }
        h[:z] = n
        m = h[:a]
      end
    end
  end

  def test_a_hash_holding_an_array_is_refused
    refused("h[:a] = n on { a: 1, list: [1] }", /A Hash made as the game plays, written, holding more than numbers and names/) do
      m = n = 0
      game_loop do
        n += 1
        h = { a: 1, list: [1] }
        h[:a] = n
        m = h[:a]
      end
    end
  end
end
