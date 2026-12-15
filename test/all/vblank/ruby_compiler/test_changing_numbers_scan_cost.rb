# frozen_string_literal: true

require "test_helper"
require "stringio"

# A part whose `initialize` calls two methods of its own, so the scan reads three methods of it.
class ScanCostLongPart
  def self.===(object) = super

  def initialize(menu)
    @menu = menu
    declare
    declare_again
  end

  def declare = @first = @menu.selection
  def declare_again = @second = @menu.selection
end

# A part whose `initialize` is the one method the scan reads.
class ScanCostShortPart
  def self.===(object) = super

  def initialize(menu) = @first = menu.selection
end

# A menu with a number the game changes.
class ScanCostMenu
  attr_reader :selection

  def initialize = @selection = 2
end

# The rule that says where a number the game changes is handed on works out which of the objects
# setup made are of a class once for the class, not again for each method of it that it reads.
class TestChangingNumbersScanCost < Minitest::Test
  def test_the_objects_of_a_class_are_picked_out_once_however_many_methods_are_read
    asked = Hash.new(0)
    scanning = false
    watch = TracePoint.new(:call, :return) do |point|
      if point.method_id == :scan_class
        scanning = point.event == :call
      elsif scanning && point.event == :call && point.method_id == :===
        asked[point.self] += 1
      end
    end
    # This thread's calls alone: without Ractors the other tests run in threads beside it.
    watch.enable(target_thread: Thread.current) { build_with_both_parts }

    assert_operator asked.fetch(ScanCostShortPart), :>, 0
    assert_equal asked.fetch(ScanCostShortPart), asked.fetch(ScanCostLongPart)
  end

  private

  def build_with_both_parts
    VBlank.build("SCANCOST", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      @menu = ScanCostMenu.new
      @long = ScanCostLongPart.new(@menu)
      @short = ScanCostShortPart.new(@menu)
      game_loop { fill_rect 0, 0, 4, 4, :white }
    end
  end
end
