# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `delete` on a Hash the game keeps, and a key the game works out in a Hash it changes: every key
# the source writes is a slot with a flag, so each is held to Ruby's answers.
class TestHashDeleteAndWorkedOutKeys < Minitest::Test
  include RubyAnswers

  def test_delete_a_key_setup_wrote
    agrees("h.delete(:b) under a test", reads: %i[m o p q], passes: 6) do
      h = { a: 1, b: 2 }
      m = o = p = q = n = 0
      game_loop do
        n += 1
        q = h.delete(:b) || -1 if n == 3
        m = h[:b].nil? ? -1 : h[:b]
        o = h.size
        p = h.key?(:b) ? 1 : 0
      end
    end
  end

  def test_delete_then_give_the_key_again
    agrees("h.delete(:a), then h[:a] = n", reads: %i[m o], passes: 7) do
      h = { a: 1, b: 2 }
      m = o = n = 0
      game_loop do
        n += 1
        h.delete(:a) if n.odd?
        h[:a] = n * 10 if n == 4
        m = h[:a] || -5
        o = h.size
      end
    end
  end

  def test_dup_held_in_a_place_of_setup_is_a_copy
    agrees("c = h.dup, a place of setup", reads: %i[m o], passes: 4) do
      h = { a: 1, b: 2 }
      c = nil
      m = o = 0
      game_loop do
        h[:a] += 1
        c = h.dup
        h[:b] += 5
        m = c[:a] + c[:b]
        o = h[:b]
      end
    end
  end

  def test_store_merge_bang_and_clear
    agrees("h.store, h.merge!(b: n), h.update(other), h.clear", reads: %i[m o], passes: 8) do
      h = { a: 1, b: 2 }
      other = { c: 7 }
      m = o = n = 0
      game_loop do
        n += 1
        h.store(:a, n) if n == 2
        h.merge!(b: n * 3) if n == 3
        h.update(other) if n == 4
        h.clear if n == 6
        m = (h[:a] || 0) + (h[:b] || 0) + (h[:c] || 0)
        o = h.size
      end
    end
  end

  def test_delete_of_a_key_the_hash_never_held_is_nil
    agrees("h.delete(:z)", reads: %i[m o], passes: 3) do
      h = { a: 1 }
      m = o = 0
      game_loop do
        m = h.delete(:z).nil? ? 1 : 0
        o = h.size
      end
    end
  end

  def test_a_walk_after_a_delete
    agrees("each_value after delete", reads: %i[m], passes: 5) do
      h = { a: 1, b: 2, c: 4 }
      m = n = 0
      game_loop do
        n += 1
        h.delete(:b) if n == 3
        m = 0
        h.each_value { |value| m += value }
      end
    end
  end

  def test_a_hash_made_each_pass_deleted_from
    agrees("h = { a: 1, b: 2 }, h.delete(:a) if n.odd?", reads: %i[m], passes: 5) do
      m = n = 0
      game_loop do
        n += 1
        h = { a: n, b: 2 }
        h.delete(:a) if n.odd?
        m += h.size * 10 + (h[:a] || 0)
      end
    end
  end

  def test_a_key_the_game_works_out_is_written_and_read
    agrees("h[at] += 1 with at 0 or 1", reads: %i[m o], passes: 6) do
      h = { 0 => 1, 1 => 2 }
      at = m = o = 0
      game_loop do
        at = 1 - at
        h[at] += 1
        m = h[0]
        o = h[1]
      end
    end
  end

  def test_a_key_the_game_works_out_is_set
    agrees("h[at] = n", reads: %i[m o], passes: 6) do
      h = { a: 0, b: 0, c: 0 }
      at = m = o = n = 0
      game_loop do
        n += 1
        names = %i[a b c]
        h[names[n % 3]] = n
        m = h[:a] + h[:b]
        o = h[:c]
      end
    end
  end

  def test_a_key_the_game_works_out_below_a_bound_is_added
    agrees("h[at] = n with at below 4", reads: %i[m o], passes: 6) do
      h = { 9 => 5 }
      m = o = n = 0
      game_loop do
        n += 1
        h[n & 3] = n
        m = h[n & 3] + h[9]
        o = h.size
      end
    end
  end

  def test_a_key_the_game_works_out_is_deleted
    agrees("h.delete(at)", reads: %i[m o], passes: 6) do
      h = { 0 => 1, 1 => 2, 2 => 3 }
      m = o = n = 0
      game_loop do
        n += 1
        at = n % 3
        h.delete(at) if n > 3
        m = (h[0] || 0) + (h[1] || 0) + (h[2] || 0)
        o = h.size
      end
    end
  end

  def test_a_key_the_game_works_out_that_the_hash_cannot_hold_stops_the_game
    stops("h[at] = n with at past the keys", /none of the keys/) do
      h = { 0 => 1, 1 => 2 }
      n = 0
      game_loop do
        n += 1
        h[n] = 5
      end
    end
  end
end
