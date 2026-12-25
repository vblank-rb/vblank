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
  # both ends by one unsigned compare, so that a negative one counts from the end and one outside stops
  # the game, as Ruby has it. A list by hand tests nothing. Past it: the store, its load, the compare and its
  # branch, and after the two paths meet the place of the variables and the load again.
  CHECKED_PLACE_INSTRUCTIONS = 6
  CHECKED_PLACE_BYTES = 68

  # `k += 0` in these games is a write that shows no bound, so `k` could be anything where it is
  # read. Without it every line that sets `k` sets it to a mask, and the place is proven.
  def test_an_item_at_a_place_worked_out_costs_its_check
    array = profiled do
      xs = Array.new(7, 1)
      k = 0
      m = 0
      game_loop do
        xs[2] = k
        k += 0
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
        k += 0
        repeat(200) do |at|
          k = at & 1
          m += xs[k]
        end
      end
    end

    assert_in_delta CHECKED_PLACE_INSTRUCTIONS, (array - by_hand) / 200.0, 0.2
  end

  def test_a_place_every_line_of_the_game_sets_inside_costs_no_check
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

    assert_in_delta 0, (array - by_hand) / 200.0, 0.2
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
          m = xs[k - 1] + 1
          m = xs[k - 2] + 1 if reads > 1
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
          m = xs[k - 1] + 1
          m = xs[k - 2] + 1 if reads > 1
        end
      end
    end

    assert_operator (array.last - array.first) - (by_hand.last - by_hand.first), :<=, CHECKED_PLACE_BYTES
  end

  # A read whose nil the game tells from a number (xs[k] == 3, nil past the end): a place kept and tested
  # at both ends, the item kept, and what says it is there. By hand a game tests the place itself.
  TOLD_READ_BYTES = 0

  def test_a_read_whose_nil_the_game_tells_is_this_long
    array = [1, 2].map do |reads|
      emitted_size do
        xs = Array.new(3, 1)
        k = 0
        m = 0
        game_loop do
          k += 1
          xs[2] = k
          m += 1 if xs[k - 1] == 3
          m += 2 if xs[k - 2] == 3 && reads > 1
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
          if k - 1 >= 0 && k - 1 < 3
            m += 1 if xs[k - 1] == 3
          end
          if k - 2 >= 0 && k - 2 < 3
            m += 2 if xs[k - 2] == 3 && reads > 1
          end
        end
      end
    end

    assert_operator (array.last - array.first) - (by_hand.last - by_hand.first), :<=, TOLD_READ_BYTES
  end

  # A number handed straight to a verb that needs one stops the game on that line where it is nil,
  # so the read keeps its own stop and no byte beside it says it is nil: no more than the read used
  # in a sum.
  def test_a_read_handed_to_a_verb_costs_no_more_than_one_used_as_a_number
    handed, added = [false, true].map do |sum|
      emitted_size do
        screen :bitmap
        xs = [1, 2, 3]
        k = 0
        game_loop do
          k += 1
          xs.shift
          xs << k
          sum ? draw_number(xs[k % 4] + 0, 10, 10, :white) : draw_number(xs[k % 4], 10, 10, :white)
        end
      end
    end

    assert_operator handed, :<=, added
  end

  # A read held against a number in the code answers as nil does where there is no item: no more than the
  # check of a read used as a number.
  def test_a_read_held_against_a_number_costs_no_more_than_its_check
    compared = emitted_size do
      xs = [1, 2, 3, 4]
      k = m = 0
      game_loop do
        k += 1
        xs[2] = k
        m += 1 if xs[k] == 3
      end
    end
    added = emitted_size do
      xs = [1, 2, 3, 4]
      k = m = 0
      game_loop do
        k += 1
        xs[2] = k
        x = xs[k]
        m += 1 if x > 3
      end
    end

    assert_operator compared, :<=, added
  end

  # A read kept in a local, compared and used: Ruby's local may be nil, so the game keeps beside it whether it is,
  # and tests that where the number is used. Compared alone, or used alone, it costs a check.
  COMPARED_AND_USED_BYTES = { used_where_equal: 40, used_after: 88 }.freeze

  def test_a_read_compared_and_used_as_a_number
    used_where_equal = emitted_size do
      xs = [1, 2, 3, 4]
      @j = 0
      k = m = 0
      game_loop do
        k += 1
        xs[0] = k
        @j = k & 3
        x = xs[@j]
        m += x if x == 2
      end
    end
    used_after = emitted_size do
      xs = [1, 2, 3, 4]
      @j = 0
      k = m = 0
      game_loop do
        k += 1
        xs[0] = k
        @j = k & 3
        x = xs[@j]
        m += 1 if x == 2
        m += x
      end
    end
    # The same with the number held to a comparison nil has not, so the read keeps its stop.
    used_where_bigger = emitted_size do
      xs = [1, 2, 3, 4]
      @j = 0
      k = m = 0
      game_loop do
        k += 1
        xs[0] = k
        @j = k & 3
        x = xs[@j]
        m += x if x > 2
      end
    end
    used_after_bigger = emitted_size do
      xs = [1, 2, 3, 4]
      @j = 0
      k = m = 0
      game_loop do
        k += 1
        xs[0] = k
        @j = k & 3
        x = xs[@j]
        m += 1 if x > 2
        m += x
      end
    end

    assert_operator used_where_equal - used_where_bigger, :<=, COMPARED_AND_USED_BYTES.fetch(:used_where_equal)
    assert_operator used_after - used_after_bigger, :<=, COMPARED_AND_USED_BYTES.fetch(:used_after)
  end

  # Held against a number the game works out, it keeps whether there is an item beside it, in place of the stop.
  LAST_COMPARED_BYTES = 32

  def test_the_last_item_held_against_a_number_worked_out
    compared = emitted_size do
      q = [1]
      k = m = 0
      game_loop do
        k += 1
        q << k if q.size < 5
        m += 1 if q.last == k
      end
    end
    used = emitted_size do
      q = [1]
      k = m = 0
      game_loop do
        k += 1
        q << k if q.size < 5
        m += 1 if q.last > k
      end
    end

    assert_operator compared - used, :<=, LAST_COMPARED_BYTES
  end

  # A nil item at a known place: a byte beside the item, written beside the number, and read for a test, which
  # takes an instruction or two more than a word of a list does.
  NIL_ITEM_WRITE_BYTES = 40
  NIL_ITEM_TEST_BYTES = 16

  def test_an_item_that_may_be_nil_costs_a_byte_beside_it
    array, by_hand = %i[nothing test give].then do |works|
      [works.to_h { |work| [work, nil_items(work)] }, works.to_h { |work| [work, sentinel_items(work)] }]
    end

    assert_operator array[:test] - array[:nothing], :<=, by_hand[:test] - by_hand[:nothing] + NIL_ITEM_TEST_BYTES, "m += 1 if xs[1] emits more than by hand"
    assert_operator array[:give] - array[:nothing], :<=, by_hand[:give] - by_hand[:nothing] + NIL_ITEM_WRITE_BYTES, "xs[1] = k emits more than its two writes"
  end

  private def nil_items(work)
    emitted_size do
      xs = [1, nil, 3]
      k = 0
      m = 0
      game_loop do
        k += 1
        xs[2] = nil if k == 5
        m += 1 if work == :test && xs[1]
        xs[1] = k if work == :give
      end
    end
  end

  private def sentinel_items(work)
    emitted_size do
      xs = list :xs, capacity: 3, full_of: 1
      k = 0
      m = 0
      game_loop do
        k += 1
        xs[2] = -1 if k == 5
        m += 1 if work == :test && xs[1] != -1
        xs[1] = k if work == :give
      end
    end
  end

  # A walk's item is read where the block uses it, where that is once and nothing changes it before.
  def test_a_walk_costs_what_a_list_read_by_hand_does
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

    assert_in_delta 0, (array - by_hand) / 200.0, 0.2
  end

  # --- an Array the game never changes, against a table by hand ---

  # By hand a game reads a table the build made, which holds a place past the end inside it. Ruby's
  # Array needs no such hold where the place is proven.
  def test_an_item_of_a_table_at_a_known_place_costs_nothing
    array = emitted_size do
      xs = [3, 1, 4, 1]
      k = 0
      game_loop do
        k += 1
        k = xs[2]
      end
    end
    number = emitted_size do
      k = 0
      game_loop do
        k += 1
        k = 4
      end
    end

    assert_equal number, array
  end

  def test_an_item_of_a_table_at_a_masked_place_costs_what_a_table_s_does
    array = emitted_size do
      xs = [3, -1, 4, 1]
      ys = [100, 200, 300]
      k = 0
      m = 0
      game_loop do
        k += 1
        m = xs[k & 3]
        m += ys[k % 3]
        2.times { |at| m += ys[(k & 1) + at] }
      end
    end
    by_hand = emitted_size do
      xs = table :xs, [3, -1, 4, 1], width: :byte
      ys = table :ys, [100, 200, 300], width: :half
      k = 0
      m = 0
      game_loop do
        k += 1
        m = xs[k & 3]
        m += ys[k % 3]
        2.times { |at| m += ys[(k & 1) + at] }
      end
    end

    assert_operator array, :<=, by_hand
  end

  # Past a table by hand, whose own hold of a place (a mask, or a compare and a move for each end) the check
  # takes the place of: the store, its load, the compare and its branch, and after the two paths meet the
  # place of the variables and the load again. A console's own game that trusts its places spends none.
  TABLE_CHECK_INSTRUCTIONS = { 8 => 5, 7 => 2 }.freeze

  def test_an_item_of_a_table_at_a_place_worked_out_costs_its_check
    { 8 => [[1, 2, 3, 4, 5, 6, 7, 8]], 7 => [[1, 2, 3, 4, 5, 6, 7]] }.each do |size, (values)|
      array = profiled do
        xs = values
        k = 0
        m = 0
        game_loop do
          k += 0
          repeat(200) do |at|
            k = at & 1
            m += xs[k]
          end
        end
      end
      by_hand = profiled do
        xs = table :xs, values, width: :byte
        k = 0
        m = 0
        game_loop do
          k += 0
          repeat(200) do |at|
            k = at & 1
            m += xs[k]
          end
        end
      end

      assert_in_delta TABLE_CHECK_INSTRUCTIONS.fetch(size), (array - by_hand) / 200.0, 0.2, "#{size} items"
    end
  end

  # A walk of a hundred items reads each where the block uses it, and holds no place.
  def test_a_walk_of_a_hundred_items_costs_no_more_than_a_loop_over_a_table
    values = Array.new(100) { |at| at % 7 }
    array = profiled do
      xs = values
      m = 0
      game_loop { xs.each { |item| m += item } }
    end
    by_place = profiled do
      xs = values
      m = 0
      game_loop { 100.times { |at| m += xs[at] } }
    end
    by_hand = profiled do
      xs = table :xs, values, width: :byte
      m = 0
      game_loop { repeat(100) { |at| m += xs[at] } }
    end

    assert_operator array, :<=, by_hand
    assert_operator by_place, :<=, by_hand
  end

  # ...of flags, and of Symbols, too.
  def test_a_walk_of_flags_and_of_symbols_costs_no_more_than_a_loop_over_a_table
    lit = Array.new(100) { |at| at % 3 == 1 }
    kinds = Array.new(100) { |at| %i[fire ice rock][at % 3] }
    array = profiled do
      flags = lit
      names = kinds
      m = 0
      game_loop do
        flags.each { |flag| m += 1 if flag }
        names.each { |name| m += 2 if name == :ice }
      end
    end
    by_hand = profiled do
      flags = table :flags, lit.map { |flag| flag ? 1 : 0 }, width: :byte
      names = table :names, kinds.each_index.map { |at| at % 3 }, width: :byte
      m = 0
      game_loop do
        repeat(100) { |at| m += 1 if flags[at] != 0 } # rubocop:disable Style/NumericPredicate -- the game's test
        repeat(100) { |at| m += 2 if names[at] == 1 }
      end
    end

    assert_operator array, :<=, by_hand
  end

  # A flag, and a Symbol, at a place that is proven, against a table of numbers tested by hand.
  def test_a_flag_and_a_symbol_of_a_table_cost_what_numbers_do
    array = emitted_size do
      flags = [true, false, true, true]
      kinds = %i[fire ice rock ice]
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 1 if flags[k & 3]
        m += 2 if kinds[k & 3] == :ice
      end
    end
    by_hand = emitted_size do
      flags = table :flags, [1, 0, 1, 1], width: :byte
      kinds = table :kinds, [0, 1, 2, 1], width: :byte
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 1 if flags[k & 3] != 0 # rubocop:disable Style/NumericPredicate -- the game's test
        m += 2 if kinds[k & 3] == 1
      end
    end

    assert_operator array, :<=, by_hand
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
    rom = VBlank.build("COST", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 30, picture: false).samples_per_frame
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba]) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
