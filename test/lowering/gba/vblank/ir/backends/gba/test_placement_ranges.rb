# frozen_string_literal: true

require "test_helper"

# How Placement hands each routine the loads and calls inside its span of the code
# (Placement.within_each_range): the same answer as selecting from every item for every range.
class TestPlacementRanges < Minitest::Test
  Placement = VBlank::IR::Backends::GBA::Placement

  private def selected(items, ranges) = ranges.transform_values { |range| items.select { |item| range.cover?(item.first) } }

  private def found(items, ranges) = Placement.within_each_range(items, ranges, &:first)

  # Items given out of order, with two at one position, against ranges that overlap, touch,
  # are empty or run backwards, and one nothing falls in.
  def test_each_range_gets_the_items_a_select_would_give_in_the_order_given
    items = [[9, :a], [3, :b], [3, :c], [0, :d], [12, :e], [5, :f], [3, :g], [20, :h]]
    ranges = { whole: 0..20, overlap_low: 0..5, overlap_high: 3..12, touching: 5...9, same_start: 3..3,
               empty: 4...4, backwards: 9..3, outside: 30..40, before: -5..-1, open_end: 12...20 }

    assert_equal selected(items, ranges), found(items, ranges)
  end

  def test_no_items_gives_every_range_nothing
    ranges = { a: 0..5, b: 3...3 }

    assert_equal({ a: [], b: [] }, found([], ranges))
  end

  def test_no_ranges_gives_nothing
    assert_equal({}, found([[1, :a]], {}))
  end

  # Many routines and many items, the way a build has them, in a fixed shuffled order.
  def test_a_build_sized_set_agrees_with_selecting
    random = Random.new(7)
    items = Array.new(500) { |at| [random.rand(0...1000), at] }
    cuts = [0, *Array.new(60) { random.rand(0..1000) }.sort, 1000]
    ranges = cuts.each_cons(2).with_index.to_h { |(from, to), at| [at, from...to] }
    ranges[:overlapping] = 100..700

    assert_equal selected(items, ranges), found(items, ranges)
  end
end
