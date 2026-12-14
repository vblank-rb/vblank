# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose closure counts, which no field of the part shows.
class OutsideClosurePart
  def initialize
    count = 0
    @step = -> { count += 1 }
  end

  def tick = @step.call
end

OUTSIDE_QUEUE = { items: [1, 2, 3] }.freeze
OUTSIDE_BOX = [[0]].freeze

# A part that changes what a frozen constant holds.
class OutsideFrozenConstantPart
  def initialize(offset) = @offset = offset
  def next_item = OUTSIDE_QUEUE[:items].rotate!.first + @offset
  def bump = (OUTSIDE_BOX[0][0] += 1) + @offset
end

# A module that counts in a field of its own.
module OutsideCounter
  def self.next_number
    @n ||= 0
    @n += 1
  end
end

# A part that asks that module.
class OutsideModulePart
  def initialize(offset) = @offset = offset
  def tick = OutsideCounter.next_number + @offset
end

# A part whose method closes over a local of the class body.
class OutsideDefinedPart
  count = 0
  define_method(:tick) { count += 1 }
end

# A part that asks one method about two Arrays, one of which the game changes.
class OutsideTwoLists
  attr_reader :calm, :busy

  def initialize(calm, busy)
    @calm = calm
    @busy = busy
  end

  def first_of(list) = list[0]

  def total = first_of(calm) + first_of(busy)
end

# A method that keeps its state outside its receiver and arguments, or is asked of two lists, gives
# Ruby's answer or is refused: never another answer.
class TestStateKeptOutsideAMethodsParts < Minitest::Test
  include RubyAnswers

  COMPILER = RubyAnswers::COMPILER
  runs_on_the_main_ractor!

  # --- tests ---

  def test_a_closure_that_counts_in_a_field
    agrees("closure counter", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = OutsideClosurePart.new
      total = 0
      game_loop { total = part.tick }
    end
  end

  def test_an_array_rotated_inside_a_frozen_constant
    refused("rotated in a frozen constant", /cannot run on the console yet/) do
      screen :bitmap
      part = OutsideFrozenConstantPart.new(0)
      total = 0
      game_loop { total = part.next_item }
    end
  end

  def test_an_item_changed_inside_a_frozen_constant
    refused("changed in a frozen constant", /cannot run on the console yet/) do
      screen :bitmap
      part = OutsideFrozenConstantPart.new(0)
      total = 0
      game_loop { total = part.bump }
    end
  end

  def test_a_module_that_counts_in_a_field_of_its_own
    refused("module counter", /cannot run on the console yet/) do
      screen :bitmap
      part = OutsideModulePart.new(0)
      total = 0
      game_loop { total = part.tick }
    end
  end

  def test_a_method_defined_over_a_local
    refused("defined method counter", /cannot run on the console yet/) do
      screen :bitmap
      part = OutsideDefinedPart.new
      total = 0
      game_loop { total = part.tick }
    end
  end

  def test_a_method_asked_of_a_calm_list_and_then_a_played_one
    agrees("two lists", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      busy = [1]
      part = OutsideTwoLists.new([5], busy)
      total = 0
      game_loop do
        busy[0] += 1
        total = part.total
      end
    end
  end
end
