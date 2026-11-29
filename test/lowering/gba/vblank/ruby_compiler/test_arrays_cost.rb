# frozen_string_literal: true

require "test_helper"
require "stringio"

# What an Array of numbers the game changes costs on the Advance, on the plain Ruby compiler: the ARM
# the GBA lowering emits, against the same game written with `list` by hand and no check of any place,
# which is what a game of the console's own does with a row of numbers in its memory. A straight run of
# instructions, so its size is its cost (.claude/testing/costs.md); a loop's is counted as it runs.
class TestArraysCost < Minitest::Test
  def test_an_item_at_a_known_place_costs_what_a_list_s_does
    array = emitted_size do
      xs = [3, 1, 4, 1]
      k = 0
      game_loop do
        k += 1
        xs[-2] = k
        k = xs[1]
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 4
      [3, 1, 4, 1].each { |item| xs << item }
      k = 0
      game_loop do
        k += 1
        xs[2] = k
        k = xs[1]
      end
    end

    assert_operator array, :<=, by_hand
  end

  def test_an_item_at_a_masked_place_costs_what_a_list_s_does
    array = emitted_size do
      xs = Array.new(4, 1)
      k = 0
      m = 0
      game_loop do
        k += 1
        xs[k & 3] = k
        m = xs[k % 4]
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 4, full_of: 1
      k = 0
      m = 0
      game_loop do
        k += 1
        xs[k & 3] = k
        m = xs[k % 4]
      end
    end

    assert_operator array, :<=, by_hand
  end

  def test_an_item_changed_and_a_sum_cost_what_a_list_s_do
    array = emitted_size do
      xs = Array.new(3, 1)
      m = 0
      game_loop do
        xs[0] += 1
        m = xs.sum
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 3, full_of: 1
      m = 0
      game_loop do
        xs[0] = xs[0] + 1
        m = xs.sum
      end
    end

    assert_operator array, :<=, by_hand
  end

  # A place the game works out, and nothing proves is in the Array, is kept in a variable and tested at
  # both ends, so that a negative one counts from the end and one outside stops the game, as Ruby has
  # it. A list by hand tests nothing. Measured on this file's games: a gap to mend with one unsigned
  # compare, which the IR has no word for.
  CHECKED_PLACE_INSTRUCTIONS = 9
  CHECKED_PLACE_BYTES = 96

  def test_an_item_at_a_place_worked_out_costs_its_check
    array = profiled do
      xs = Array.new(7, 1)
      k = 0
      m = 0
      game_loop do
        xs[2] = k
        repeat(200) do |at|
          k = at & 1
          m += xs[k]
        end
      end
    end
    by_hand = profiled do
      xs = list :xs, capacity: 7, full_of: 1
      k = 0
      m = 0
      game_loop do
        xs[2] = k
        repeat(200) do |at|
          k = at & 1
          m += xs[k]
        end
      end
    end

    assert_in_delta CHECKED_PLACE_INSTRUCTIONS, (array - by_hand) / 200.0, 0.2
  end

  def test_a_check_s_code_is_this_long
    array = [1, 2].map do |reads|
      emitted_size do
        xs = Array.new(3, 1)
        k = 0
        m = 0
        game_loop do
          k += 1
          xs[2] = k
          m = xs[k - 1]
          m = xs[k - 2] if reads > 1
        end
      end
    end
    by_hand = [1, 2].map do |reads|
      emitted_size do
        xs = list :xs, capacity: 3, full_of: 1
        k = 0
        m = 0
        game_loop do
          k += 1
          xs[2] = k
          m = xs[k - 1]
          m = xs[k - 2] if reads > 1
        end
      end
    end

    assert_operator (array.last - array.first) - (by_hand.last - by_hand.first), :<=, CHECKED_PLACE_BYTES
  end

  # What a walk keeps each item in, a store and a load a round past a list read where it is used: a
  # gap to mend where the block reads the item before the Array can change.
  WALKED_ITEM_INSTRUCTIONS = 2

  def test_a_walk_costs_its_item_s_copy
    array = profiled do
      xs = Array.new(200, 1)
      m = 0
      game_loop do
        xs[2] = m
        xs.each { |item| m += item }
      end
    end
    by_hand = profiled do
      xs = list :xs, capacity: 200, full_of: 1
      m = 0
      game_loop do
        xs[2] = m
        repeat(200) { |at| m += xs[at] }
      end
    end

    assert_in_delta WALKED_ITEM_INSTRUCTIONS, (array - by_hand) / 200.0, 0.2
  end

  # A `shift` whose answer nothing uses is nothing on an empty Array, which is tested: three
  # instructions past a list by hand.
  EMPTY_TEST_BYTES = 12

  def test_a_queue_costs_its_test_for_an_empty_one
    array = emitted_size do
      q = Array.new(capacity: 4)
      k = 0
      game_loop do
        k += 1
        q << k
        q.shift if q.size > 3
      end
    end
    by_hand = emitted_size do
      q = list :q, capacity: 4
      k = 0
      game_loop do
        k += 1
        q << k
        q.shift if q.length > 3
      end
    end

    assert_operator array - by_hand, :<=, EMPTY_TEST_BYTES
  end

  private

  # The instructions the game made of the block runs a frame.
  def profiled(&game)
    rom = VBlank.build("COST", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 30, picture: false).samples_per_frame
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
