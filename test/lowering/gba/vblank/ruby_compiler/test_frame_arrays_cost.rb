# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the Arrays per-frame code makes cost on the Advance, on the plain Ruby compiler: the ARM the GBA lowering emits, against
# the same game written by hand. A straight run of instructions, so its size is its cost
# (.claude/testing/costs.md); a loop's is counted as it runs.
class TestFrameArraysCost < Minitest::Test
  # Made with its items and changed at known places: a list by hand, its items set.
  def test_one_made_with_its_items_costs_what_a_list_s_writes_do
    array = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        q = [k, 2, 3]
        q[1] += k
        m = q.sum
      end
    end
    by_hand = emitted_size do
      q = list :q, capacity: 3, full_of: 0
      k = 0
      m = 0
      game_loop do
        k += 1
        q[0] = k
        q[1] = 2
        q[2] = 3
        q[1] = q[1] + k
        m = q.sum
      end
    end

    assert_operator array, :<=, by_hand
  end

  # Made empty and added to: past a list whose items are set, its size is emptied, and each `<<` tests for a full list and adds
  # one to it, as `push` on a list by hand does.
  def test_one_made_empty_and_added_to_costs_what_a_list_s_pushes_do
    array = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        q = []
        q << k
        q << 2
        q << 3
        m = q.sum
      end
    end
    by_hand = emitted_size do
      q = list :q, capacity: 3
      k = 0
      m = 0
      game_loop do
        k += 1
        3.times { q.pop }
        q.push k
        q.push 2
        q.push 3
        m = q.sum
      end
    end

    assert_operator array, :<=, by_hand
  end

  # One that is only read is its items: no room, no write.
  def test_one_only_read_costs_nothing
    array = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        q = [k, 2, 3]
        m = q[0] + q[2] + q.size
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = k + 3 + 3
      end
    end

    assert_operator array, :<=, by_hand
  end

  # Two numbers kept as Ruby takes them, and two stores.
  def test_a_swap_costs_what_a_swap_of_two_numbers_does
    swapped = emitted_size do
      xs = [1, 2, 3, 4]
      ys = [5, 6, 7, 8]
      k = 0
      game_loop do
        k += 1
        xs, ys = ys, xs
        xs[k & 3] = k
      end
    end
    with_one_store = emitted_size do
      xs = [1, 2, 3, 4]
      ys = [5, 6, 7, 8]
      k = 0
      game_loop do
        k += 1
        xs = ys
        xs[k & 3] = k
      end
    end
    numbers = emitted_size do
      xs = 4
      ys = 7
      k = 0
      game_loop do
        k += 1
        xs, ys = ys, xs
        k += xs
      end
    end
    number = emitted_size do
      xs = 4
      ys = 7
      k = 0
      game_loop do
        k += 1
        xs = ys
        k += xs
      end
    end

    assert_operator swapped - with_one_store, :<=, numbers - number
  end

  # A read through a place that holds either of two Arrays: where the row starts is loaded and added to the item's place.
  ROW_READ_BYTES = 16

  def test_a_read_through_a_place_of_several_costs_its_row
    through = [1, 2].map do |reads|
      emitted_size do
        xs = [1, 2, 3, 4]
        ys = [5, 6, 7, 8]
        k = 0
        m = 0
        game_loop do
          k += 1
          xs, ys = ys, xs
          m = xs[k & 3]
          m += xs[m & 3] if reads > 1
        end
      end
    end
    known = [1, 2].map do |reads|
      emitted_size do
        xs = [1, 2, 3, 4]
        k = 0
        m = 0
        game_loop do
          k += 1
          xs[1] = k
          m = xs[k & 3]
          m += xs[m & 3] if reads > 1
        end
      end
    end

    assert_operator (through.last - through.first) - (known.last - known.first), :<=, ROW_READ_BYTES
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
