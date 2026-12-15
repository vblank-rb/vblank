# frozen_string_literal: true

require "test_helper"

# A part whose `initialize` calls several methods of its own, so the scan reads a queue of methods.
class ChangingCostPart
  def initialize
    first
    second
    third
    fourth
  end

  def first = second
  def second = third
  def third = fourth
  def fourth = nil
end

# The objects setup made, counting each pass made over them.
class CountedMade < Array
  attr_reader :passes

  def each(*, &) = counted { super }
  def map(*, &) = counted { super }
  def select(*, &) = counted { super }
  def filter_map(*, &) = counted { super }
  def group_by(*, &) = counted { super }

  private

  def counted
    @passes = (@passes || 0) + 1
    yield
  end
end

# What finding a hand-over costs when setup makes many objects (a data pack makes thousands).
class TestChangingNumbersCost < Minitest::Test
  def test_passes_over_made_objects_do_not_grow_with_the_methods_scanned
    made = CountedMade.new(Array.new(200) { ChangingCostPart.new })
    scan = VBlank::RubyCompiler::ChangingNumbers.new(places: nil, setup: nil, binding: nil, game: nil,
                                                     made: made)

    assert_empty scan.handed_on
    # One pass names the classes and one picks each class's objects. Five methods are scanned, and a
    # pass over every object for each of them is the work this holds off.
    assert_operator made.passes, :<=, 3
  end
end
