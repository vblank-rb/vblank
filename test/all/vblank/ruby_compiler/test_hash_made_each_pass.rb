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

  def test_a_hash_holding_an_array_is_written
    agrees("h[:a] = n on { a: 1, list: [1] }", reads: %i[m o], passes: 4) do
      m = o = n = 0
      game_loop do
        n += 1
        h = { a: 1, list: [1, 2] }
        h[:a] = n
        h[:list][0] += n
        m = h[:a] + h[:list][0]
        o += h[:list].sum
      end
    end
  end

  def test_a_hash_holding_an_array_that_a_test_grows
    agrees("an Array item pushed under a test", reads: %i[m], passes: 5) do
      m = n = 0
      game_loop do
        n += 1
        h = { count: 0, list: [] }
        h[:count] += n
        h[:list] << n if n.odd?
        m += h[:count] + h[:list].size
      end
    end
  end

  # A copy of a Hash the game changes holds the numbers the Hash held when the copy was made.
  def test_a_dup_in_the_pass_keeps_what_the_hash_held
    agrees("g = h.dup, then h[:a] += 1", reads: %i[m o], passes: 3) do
      h = { a: 1, b: 2 }
      m = o = 0
      game_loop do
        g = h.dup
        h[:a] += 1
        g[:b] += h[:a]
        m = g[:a]
        o = g[:b]
      end
    end
  end

  def test_select_and_reject_copy_the_pairs_they_keep
    agrees("h.select and h.reject with a test of the key", reads: %i[m o p], passes: 3) do
      h = { a: 1, b: 2, c: 3 }
      m = o = p = 0
      game_loop do
        s = h.select { |key, _value| key != :b }
        r = h.reject { |key, _value| key != :b }
        h[:a] += 1
        h[:c] += 10
        m = s[:a] + s[:c]
        o = s.size
        p = r[:b] + r.size
      end
    end
  end

  def test_merge_gives_a_copy_with_the_other_items_over_it
    agrees("h.merge(c: 3) and h.merge(g)", reads: %i[m o], passes: 3) do
      h = { a: 1, b: 2 }
      g = { b: 20, c: 30 }
      m = o = 0
      game_loop do
        h[:a] += 1
        e = h.merge(c: 3)
        f = h.merge(g)
        h[:b] += 5
        m = e[:a] + e[:b] + e[:c]
        o = f[:a] + f[:b] + f[:c] + f.size
      end
    end
  end

  def test_a_select_whose_test_the_game_works_out
    agrees("h.select { value > n }", reads: %i[m o p], passes: 6) do
      h = { a: 1, b: 2, c: 5 }
      m = o = p = n = 0
      game_loop do
        n += 1
        h[:a] += n
        s = h.select { |_key, value| value > n }
        m = s.size
        o = s.key?(:b) ? 1 : 0
        p += s[:c] || 0
      end
    end
  end

  def test_a_select_of_numbers_setup_wrote_whose_test_the_game_works_out
    agrees("{ a: 1, b: 2, c: 3 }.select { value > n }, read at a key", reads: %i[m o], passes: 5) do
      h = { a: 1, b: 2, c: 3 }
      m = o = n = 0
      game_loop do
        n += 1
        s = h.select { |_key, value| value > n }
        m += s[:b] || 10
        o = s.size
      end
    end
  end

  def test_a_reject_whose_test_the_game_works_out
    agrees("h.reject { value > n }", reads: %i[m o p], passes: 6) do
      h = { a: 1, b: 2, c: 5 }
      m = o = p = n = 0
      game_loop do
        n += 1
        h[:a] += n
        s = h.reject { |_key, value| value > n }
        m = s.size
        o = s.key?(:a) ? 1 : 0
        s.each_value { |value| p += value }
      end
    end
  end
end
