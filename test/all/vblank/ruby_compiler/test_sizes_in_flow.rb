# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A check of an Array's size that the lines before it have answered is left out (`:sizes_in_flow`, IR::KnownSizes). Each case
# here is one that must keep the check, since a line between changed the size: a shift, a call, a loop's second turn, a
# branch, an Array made again. The game stops as Ruby's does where the Array is empty or full, and answers as Ruby's does
# where it is not. What the shortcut saves is test_sizes_in_flow_cost.rb's.
class TestSizesInFlow < Minitest::Test
  include RubyAnswers

  EMPTY = /no such item/
  FULL = /is full/

  def test_pushes_to_an_array_made_empty_and_the_ends_read_after_them
    agrees("push, push, last, first", reads: %i[a total], passes: 4, on: COMPILER) do
      xs = Array.new(capacity: 6)
      a = 0
      total = 0
      game_loop do
        a += 1
        xs = Array.new(capacity: 6)
        xs.push a
        xs.push a + 10
        total += xs.last + xs.first
      end
    end
  end

  def test_a_push_past_the_room_of_an_array_made_empty_stops
    stops("three pushes into room for two", FULL, on: COMPILER) do
      xs = Array.new(capacity: 2)
      a = 0
      game_loop do
        a += 1
        xs = Array.new(capacity: 2)
        xs.push 1
        xs.push 2
        xs.push 3
      end
    end
  end

  def test_the_end_read_after_a_shift_stops_on_the_empty_array
    stops("last, shift, last", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      a = 0
      b = 0
      game_loop do
        a += 1
        b += xs.last
        xs.shift
        b += xs.last
      end
    end
  end

  def test_the_end_read_after_a_pop_in_a_routine_stops_on_the_empty_array
    stops("last, call that pops, last", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      b = 0
      func(:drain) { xs.pop }
      game_loop do
        b += xs.last
        call :drain
        b += xs.last
      end
    end
  end

  def test_the_end_read_in_a_loop_whose_block_takes_an_item_stops_on_its_third_turn
    stops("repeat { last; shift }", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      xs.push 8
      b = 0
      game_loop do
        repeat(3) do
          b += xs.last
          xs.shift
        end
      end
    end
  end

  def test_the_end_read_after_a_branch_that_may_take_an_item
    agrees("shift on some passes", reads: %i[a b], passes: 4, on: COMPILER) do
      xs = Array.new(capacity: 8)
      a = 0
      b = 0
      4.times { |i| xs.push i + 1 }
      game_loop do
        a += 1
        b += xs.last
        xs.shift if a.odd?
        b += xs.last
      end
    end
    stops("shift on the pass that empties it", EMPTY, passes: 3, on: COMPILER) do
      xs = Array.new(capacity: 8)
      a = 0
      b = 0
      xs.push 1
      game_loop do
        a += 1
        b += xs.last
        xs.shift if a == 2
        b += xs.last
      end
    end
  end

  def test_a_second_name_for_the_array_that_a_routine_empties
    stops("last, call that empties through its own name, last", EMPTY, on: COMPILER) do
      items = Array.new(capacity: 4)
      items.push 3
      b = 0
      func(:empty_it) { items.clear }
      game_loop do
        b += items.last
        call :empty_it
        b += items.last
      end
    end
  end

  def test_an_array_given_again_in_the_pass_is_empty_where_it_was_given
    stops("last, new Array, last", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 3
      b = 0
      game_loop do
        b += xs.last
        xs = Array.new(capacity: 4)
        b += xs.last
      end
    end
  end

  def test_the_end_read_inside_a_walk_over_another_array_that_changes_this_one
    stops("each over ys, shift xs, last xs", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 3
      ys = [1, 2]
      b = 0
      game_loop do
        ys.each do |y|
          b += xs.last + y
          xs.shift
        end
      end
    end
  end

  def test_the_end_read_in_the_scene_the_game_switches_to
    stops("scene one takes the last item, scene two reads the end", EMPTY, passes: 3, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      b = 0
      now = :first
      game_loop { call now }
      scene :first do
        b += xs.last
        xs.shift
        now = :second
      end
      scene :second do
        b += xs.last
      end
    end
  end

  def test_the_end_read_after_an_every_block_that_takes_an_item
    stops("every(1) { shift } between two reads", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      b = 0
      game_loop do
        b += xs.last
        every(1) { xs.shift }
        b += xs.last
      end
    end
  end

  def test_the_end_read_after_an_after_block_that_takes_an_item
    stops("after(1) { shift } between two reads", EMPTY, passes: 4, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      xs.push 8
      b = 0
      game_loop do
        b += xs.last
        after(2) { xs.shift }
        xs.shift
        b += xs.last
      end
    end
  end

  def test_the_end_read_after_a_change_through_a_second_name
    stops("last, shift through another name, last", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 7
      other = xs
      b = 0
      game_loop do
        b += xs.last
        other.shift
        b += xs.last
      end
    end
  end

  def test_a_push_after_a_branch_that_may_fill_the_array
    stops("fresh Array, branch that pushes to the room, push", FULL, passes: 4, on: COMPILER) do
      xs = Array.new(capacity: 2)
      a = 0
      game_loop do
        a += 1
        xs = Array.new(capacity: 2)
        xs.push 1
        xs.push 2 if a > 2
        xs.push 3
        xs.push 4
      end
    end
  end
  # A list of bytes keeps the low bits of what is put in it, so a 256 put in one reads as 0.
  def test_a_byte_cell_written_with_256_is_not_known_to_hold_256
    stops("fraction divided by a byte cell holding 256", /divides a fraction by 0/, on: COMPILER) do
      xs = Array.new(4, 0, width: :byte)
      b = 0.0
      f = 1.5
      game_loop do
        xs[0] = 256
        b = f / xs[0]
      end
    end
  end
  # A loop's test is worked out again before every round, so the check of its read cannot use what the lines before the loop knew.
  def test_the_end_read_in_a_while_test_stops_when_the_block_empties_the_array
    stops("a while test reading last, a block that pops", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 1
      xs.push 2
      total = 0
      game_loop do
        total += 1
        while xs.last > 0
          xs.pop
        end
      end
    end
  end

  def test_the_end_read_in_an_until_test_stops_when_the_block_empties_the_array
    stops("an until test reading first, a block that shifts", EMPTY, on: COMPILER) do
      xs = Array.new(capacity: 4)
      xs.push 1
      xs.push 2
      total = 0
      game_loop do
        total += 1
        until xs.first < 0
          xs.shift
        end
      end
    end
  end
end
