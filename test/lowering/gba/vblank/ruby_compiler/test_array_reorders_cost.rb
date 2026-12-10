# frozen_string_literal: true

require "test_helper"
require "stringio"

# A spark a game keeps in an Array and takes out once it has burnt down.
CostSpark = Struct.new(:life, :y)

# What taking items out of the middle of an Array, and sorting one, cost on the Advance, on the plain Ruby compiler:
# the ARM the GBA lowering emits, or the work a frame does as the profiler counts it, against the same job written by
# hand with `list`, as a game of the console's own does it: a walk that keeps an item by moving it down, and the list's
# own insertion sort (DSL::List#sort!).
class TestArrayReordersCost < Minitest::Test
  # A walk that moves each kept item down and drops what is left at the end, as by hand.
  def test_delete_if_of_numbers_costs_what_a_walk_by_hand_does
    array = emitted_size do
      xs = [5, 1, 4, 1, 5, 9, 2, 6]
      game_loop do
        xs.delete_if { |x| x == 1 }
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 8
      8.times { |at| xs << ((at * 5) % 9) }
      kept = 0
      count = 0
      game_loop do
        kept = 0
        count = xs.length
        repeat(count) do |at|
          if xs[at] != 1
            xs[kept] = xs[at]
            kept += 1
          end
        end
        repeat(xs.length - kept) { xs.pop }
      end
    end

    assert_operator array, :<=, by_hand
  end

  # The work of sorting eight numbers that are nearly in order each frame, the job a sort does every frame in a game,
  # against the list's own sort by hand. The sort here is written where the line is; the list's is a routine.
  SORT_WORK_PAST_BY_HAND = 0.05

  def test_sort_of_numbers_costs_what_a_list_s_sort_does
    array = profiled do
      xs = [3, 1, 4, 1, 5, 9, 2, 6]
      n = 0
      game_loop do
        n += 1
        xs[n & 7] = (n * 37) & 63
        xs.sort!
      end
    end
    by_hand = profiled do
      xs = list :xs, capacity: 8
      8.times { |at| xs << ((at * 3) % 7) }
      n = 0
      game_loop do
        n += 1
        xs[n & 7] = (n * 37) & 63
        xs.sort!
      end
    end

    assert_operator array, :<=, by_hand * (1 + SORT_WORK_PAST_BY_HAND), [array, by_hand].inspect
  end

  # Sparks sorted by height each frame, the key being one field of the spark: the field is read
  # through the spark's slot where the sort compares, and the held spark's once a round, with no key
  # list. By hand: an insertion sort of the two lists the sparks are kept in, by one of them. What
  # is left is the object's own reference: each comparison reads the slot's number from the Array's
  # list and then the field at it, one list read more than parallel lists, the same read as
  # MOVED_FIELD_READ_BYTES in test_object_arrays_cost.rb.
  SORT_BY_WORK_PAST_BY_HAND = 0.13

  def test_sort_by_of_objects_costs_what_a_sort_of_parallel_lists_by_hand_does
    array = profiled do
      sparks = Array.new(8) { |at| CostSpark.new(at, (at * 5) % 8) }
      n = 0
      game_loop do
        n += 1
        sparks[n & 7].y = (n * 37) & 63
        sparks.sort_by!(&:y)
      end
    end
    by_hand = profiled do
      lives = list :lives, capacity: 8
      ys = list :ys, capacity: 8
      8.times do |at|
        lives << at
        ys << ((at * 5) % 8)
      end
      n = 0
      game_loop do
        n += 1
        ys[n & 7] = (n * 37) & 63
        from = 1
        while from < 8
          held_y = ys[from]
          held_life = lives[from]
          at = from - 1
          while at >= 0 && ys[at] > held_y
            ys[at + 1] = ys[at]
            lives[at + 1] = lives[at]
            at -= 1
          end
          ys[at + 1] = held_y
          lives[at + 1] = held_life
          from += 1
        end
      end
    end

    assert_operator array, :<=, by_hand * (1 + SORT_BY_WORK_PAST_BY_HAND), [array, by_hand].inspect
  end

  private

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
