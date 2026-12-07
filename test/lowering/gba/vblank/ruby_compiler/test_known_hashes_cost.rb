# frozen_string_literal: true

require "test_helper"

# What a Hash setup made costs on the Advance, read at a key the game works out, on the plain Ruby compiler:
# the ARM the GBA lowering emits, against the same game written over Arrays by hand, which is what a game of
# the console's own does with a table of numbers in its cartridge. A straight run of instructions, so its size
# is its cost (.claude/testing/costs.md); a search's loop is the same loop in both.
class TestKnownHashesCost < Minitest::Test
  def test_keys_from_nought_at_a_proven_key_cost_what_an_array_s_place_does
    hash = emitted_size do
      h = { 0 => 7, 1 => 5, 2 => 9, 3 => 4 }
      k = m = 0
      game_loop do
        k += 1
        m += h[k & 3]
      end
    end
    array = emitted_size do
      xs = [7, 5, 9, 4]
      k = m = 0
      game_loop do
        k += 1
        m += xs[k & 3]
      end
    end

    assert_operator hash, :<=, array
  end

  def test_keys_in_a_run_cost_what_an_array_s_place_tested_by_hand_does
    hash = emitted_size do
      h = { 4 => 7, 5 => 5, 6 => 9 }
      k = m = 0
      game_loop do
        k += 1
        m += h.fetch(k, 1)
      end
    end
    by_hand = emitted_size do
      xs = [7, 5, 9]
      k = m = 0
      game_loop do
        k += 1
        at = k - 4
        m += at >= 0 && at < 3 ? xs[at] : 1
      end
    end

    assert_operator hash, :<=, by_hand
  end

  def test_keys_apart_cost_what_a_search_by_hand_does
    hash = emitted_size do
      h = { 30 => 4, -4 => 2, 7 => 11, 100 => 3, 8 => 6, 9 => 1 }
      k = m = 0
      game_loop do
        k += 1
        m += h.fetch(k, 1)
      end
    end
    by_hand = emitted_size do
      keys = [-4, 7, 8, 9, 30, 100]
      values = [2, 11, 6, 1, 4, 3]
      k = m = 0
      game_loop do
        k += 1
        found = 1
        6.times do |at|
          if keys[at] == k
            found = values[at]
            break
          end
        end
        m += found
      end
    end

    assert_operator hash, :<=, by_hand
  end

  private def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
