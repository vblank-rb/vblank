# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Hash that gains a key while the game plays, on a side of a test the game works out or in a Hash
# made each pass: every key is written in the source, so the Hash keeps a slot and a present flag
# for each.
class TestHashKeysAdded < Minitest::Test
  include RubyAnswers

  def test_a_key_added_under_a_test_on_a_hash_setup_made
    agrees("h[:b] = n if n > 2, read, key? and size", reads: %i[m o p q], passes: 6) do
      h = { a: 1 }
      m = o = p = q = n = 0
      game_loop do
        n += 1
        h[:b] = n if n > 2
        m = h[:b].nil? ? -1 : h[:b]
        o = h.key?(:b) ? 1 : 0
        p = h.size
        q = h[:a]
      end
    end
  end

  def test_a_key_added_then_changed
    agrees("h[:b] = 5, then h[:b] += n", reads: %i[m o], passes: 6) do
      h = { a: 1 }
      m = o = n = 0
      game_loop do
        n += 1
        if n == 2
          h[:b] = 5
        elsif n > 2
          h[:b] += n
        end
        m = h.fetch(:b, 0)
        o = h.size
      end
    end
  end

  def test_a_key_added_to_a_hash_made_each_pass
    agrees("h = { a: 1 }, h[:z] = n", reads: %i[m o p], passes: 4) do
      m = o = p = n = 0
      game_loop do
        n += 1
        h = { a: 1 }
        h[:z] = n
        m = h[:a] + h[:z]
        o = h.size
        p = h.key?(:z) ? 1 : 0
      end
    end
  end

  def test_a_key_added_under_a_test_to_a_hash_made_each_pass
    agrees("h = { a: 1 }, h[:z] = n if n.odd?", reads: %i[m o p], passes: 5) do
      m = o = p = n = 0
      game_loop do
        n += 1
        h = { a: 1 }
        h[:z] = n if n.odd?
        m += h[:z].nil? ? 0 : h[:z]
        o = h.size
        p = h.key?(:z) ? 1 : 0
      end
    end
  end

  def test_fetch_of_a_key_not_added_yet_stops_the_game_as_ruby_does
    stops("h.fetch(:b) before the key is added", /key not found/) do
      h = { a: 1 }
      n = 0
      game_loop do
        n += 1
        h[:b] = n if n > 2
        h.fetch(:b)
      end
    end
  end

  def test_a_write_at_a_worked_out_key_with_no_key_like_it_is_refused_as_not_built_yet
    refused("h[n] = 1, in a Hash of Symbol keys", /`\[\]=` at a key the game works out, in a Hash with no key like it is not built yet/) do
      h = { a: 1 }
      n = 0
      game_loop do
        n += 1
        h[n] = 1
      end
    end
  end

  def test_the_two_refusals_do_not_claim_a_limit_of_the_console
    [
      proc { h = { a: 1 }; n = 0; game_loop { n += 1; h[:b] = n if n > 2; n += h.keys.size } },
      proc { h = { a: 1 }; n = 0; game_loop { n += 1; h[n] = 1 } }
    ].each do |game|
      error = assert_raises(StandardError) { built_program(:compiled, &game) }

      assert_includes error.message, "is not built yet on the plain Ruby compiler"
      refute_includes error.message, "cannot run on the console"
      assert_includes error.message, "To fix this"
    end
  end

  def test_the_keys_of_a_hash_that_gained_a_key_are_refused_as_not_built_yet
    refused("h.keys.size after h[:b] = n", /`keys` of a Hash that gains or loses a key while the game plays is not built yet/) do
      h = { a: 1 }
      m = n = 0
      game_loop do
        n += 1
        h[:b] = n if n > 2
        m = h.keys.size
      end
    end
  end

  def test_a_walk_of_a_hash_that_gained_two_keys_is_refused
    refused("h.each_key after two added keys", /keys the game adds in an order it works out/) do
      h = { a: 1 }
      m = n = 0
      game_loop do
        n += 1
        h[:b] = n if n > 2
        h[:c] = n if n > 3
        h.each_key { m += 1 }
      end
    end
  end

  def test_a_walk_of_a_hash_that_gained_a_key
    agrees("h.each_value with an added key", reads: %i[m o], passes: 5) do
      h = { a: 1, b: 2 }
      m = o = n = 0
      game_loop do
        n += 1
        h[:c] = n * 10 if n > 2
        m = 0
        h.each_value { |value| m += value }
        o = 0
        h.each_key { |_key| o += 1 }
      end
    end
  end
end
