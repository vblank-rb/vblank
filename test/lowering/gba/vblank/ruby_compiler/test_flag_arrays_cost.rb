# frozen_string_literal: true

require "test_helper"

# What an Array of true and false, or of Symbols, the game changes costs on the Advance, on the plain Ruby compiler: the
# ARM the GBA lowering emits, against the same game written with a byte `list` by hand, a 0 or 1 an item and the
# number of each name. Each item is a byte, so a read, a write and a test of one is the list's own. A straight run of
# instructions, so its size is its cost (.claude/testing/costs.md).
class TestFlagArraysCost < Minitest::Test
  # The measurement's source is the byte list a game of the console's own keeps its flags in (one byte an item).
  def test_flags_cost_what_a_byte_list_of_zeros_and_ones_does
    array = emitted_size do
      taken = [false, false, false, false]
      k = 0
      m = 0
      game_loop do
        k += 1
        taken[k & 3] = k > 2
        m += 1 if taken[(k + 1) & 3]
      end
    end
    by_hand = emitted_size do
      taken = list :taken, capacity: 4, width: :byte, full_of: 0
      k = 0
      m = 0
      game_loop do
        k += 1
        taken[k & 3] = (k > 2 ? 1 : 0)
        m += 1 if taken[(k + 1) & 3] != 0
      end
    end

    assert_operator array, :<=, by_hand + 16
  end

  def test_symbols_cost_what_a_byte_list_of_state_numbers_does
    array = emitted_size do
      states = %i[idle walk jump idle]
      k = 0
      m = 0
      game_loop do
        k += 1
        states[k & 3] = :jump
        m += 1 if states[(k + 1) & 3] == :jump
      end
    end
    by_hand = emitted_size do
      states = list :states, capacity: 4, width: :byte
      [0, 1, 2, 0].each { |item| states << item }
      k = 0
      m = 0
      game_loop do
        k += 1
        states[k & 3] = 2
        m += 1 if states[(k + 1) & 3] == 2
      end
    end

    assert_operator array, :<=, by_hand + 16
  end

  private

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
