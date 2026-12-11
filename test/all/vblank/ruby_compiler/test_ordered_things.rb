# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct that orders itself by its y, smallest first, with Comparable's tests.
OrderedLow = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = y <=> other.y
end

# The same order the other way round, written as the other thing's y first.
OrderedHigh = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = other.y <=> y
end

# An order of two fields: y, and where level, x.
OrderedTied = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = [y, x] <=> [other.y, other.x]
end

# Things that order themselves: `sort!`, `min`, `max` and `minmax` of an Array of them, held to
# Ruby's own answers (RubyAnswers). Ruby asks the thing's own `<=>`, so what the game's `<=>` says
# is what the Array's order is.
class TestOrderedThings < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "OrderedLow", "OrderedHigh", "OrderedTied"]

  def test_sort_of_things_orders_by_their_own_order
    agrees("sort! of OrderedLow", reads: %i[first last]) do
      things = Array.new(capacity: 4)
      started = first = last = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 3], [20, 0]].each { |x, y| things << OrderedLow.new(x, y) }
          started = 1
        end
        things.sort!
        things.each_with_index do |thing, at|
          first = thing.x if at == 0
          last = thing.x if at == 3
        end
      end
    end
  end

  def test_sort_of_things_ordered_the_other_way_round
    agrees("sort! of OrderedHigh", reads: %i[first last]) do
      things = Array.new(capacity: 4)
      started = first = last = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 3], [20, 0]].each { |x, y| things << OrderedHigh.new(x, y) }
          started = 1
        end
        things.sort!
        things.each_with_index do |thing, at|
          first = thing.x if at == 0
          last = thing.x if at == 3
        end
      end
    end
  end

  def test_sort_of_things_ordered_by_two_fields_puts_level_ys_by_x
    agrees("sort! of OrderedTied", reads: %i[order]) do
      things = Array.new(capacity: 5)
      started = order = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 2], [20, 1], [40, 0]].each { |x, y| things << OrderedTied.new(x, y) }
          started = 1
        end
        things.sort!
        order = 0
        things.each { |thing| order = (order * 10) + (thing.x / 10) }
      end
    end
  end

  def test_min_and_max_of_things_keep_the_first_of_level_ones
    agrees("min and max of OrderedLow", reads: %i[low high], passes: 3) do
      things = Array.new(capacity: 4)
      started = low = high = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 2], [20, 1]].each { |x, y| things << OrderedLow.new(x, y) }
          started = 1
        end
        low = things.min.x
        high = things.max.x
      end
    end
  end

  def test_minmax_of_things_gives_both
    agrees("minmax of OrderedTied", reads: %i[low high]) do
      things = Array.new(capacity: 5)
      started = low = high = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 2], [20, 1], [40, 0]].each { |x, y| things << OrderedTied.new(x, y) }
          started = 1
        end
        smallest, biggest = things.minmax
        low = smallest.x
        high = biggest.x
      end
    end
  end

  def test_two_arrays_of_numbers_the_game_works_out_are_ordered_item_by_item
    agrees("[n, m] <=> [k, 2]", reads: %i[a b c d e], passes: 5) do
      n = m = k = 0
      a = b = c = d = e = 0
      game_loop do
        n += 1
        m = 4 - n
        k = 2
        a = [n, m] <=> [k, 9]
        b = [n, m] <=> [n, m]
        c = [n, m] <=> [n]
        d = [n] <=> [n, m]
        e = [m, n, 7] <=> [m, k, 3]
      end
    end
  end

  def test_clamp_gives_the_thing_itself_or_the_end_it_is_beyond
    agrees("clamp of OrderedLow between two", reads: %i[clamped], passes: 2) do
      things = Array.new(capacity: 4)
      low = OrderedLow.new(10, 3)
      high = OrderedLow.new(20, 7)
      started = clamped = 0
      game_loop do
        if started == 0
          [[1, 1], [2, 5], [3, 9], [4, 3]].each { |x, y| things << OrderedLow.new(x, y) }
          started = 1
        end
        clamped = 0
        things.each { |thing| clamped = (clamped * 100) + thing.clamp(low, high).x }
      end
    end
  end

  def test_clamp_with_no_end_on_one_side
    agrees("clamp(nil, high) and clamp(low, nil)", reads: %i[below above]) do
      things = Array.new(capacity: 2)
      low = OrderedLow.new(10, 3)
      high = OrderedLow.new(20, 7)
      started = below = above = 0
      game_loop do
        if started == 0
          [[1, 1], [2, 9]].each { |x, y| things << OrderedLow.new(x, y) }
          started = 1
        end
        below = 0
        above = 0
        things.each do |thing|
          below = (below * 100) + thing.clamp(nil, high).x
          above = (above * 100) + thing.clamp(low, nil).x
        end
      end
    end
  end

  def test_clamp_with_the_ends_the_wrong_way_round_stops
    stops("clamp(high, low)", /min argument must be less than or equal to max argument/, passes: 1) do
      things = Array.new(capacity: 2)
      low = OrderedLow.new(10, 3)
      high = OrderedLow.new(20, 7)
      kept = 0
      game_loop do
        things << OrderedLow.new(1, 1) if things.empty?
        kept = things.first.clamp(high, low).x
      end
    end
  end

  def test_min_of_no_things_is_nil
    agrees("min of an emptied Array of things", reads: %i[runs], passes: 2) do
      things = Array.new(capacity: 3)
      runs = 0
      game_loop do
        things << OrderedLow.new(1, 2)
        things.clear
        runs += 1 if things.min
        runs += 10 if (biggest = things.max)
        runs += 100 unless biggest
      end
    end
  end
end
