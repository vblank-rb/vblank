# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An object a game's setup made, which holds a table of numbers.
class SearchNumbersLevel
  def initialize = @cells = Array.new(SearchNumbersLevel::SIZE) { |at| at % 5 }
  attr_reader :cells
end

# How many numbers the search for places looks at, one by one, while a game builds.
class TestPlacesSearchNumberArrays < Minitest::Test
  include RubyAnswers

  SearchNumbersLevel::SIZE = 3000

  # Each `once` makes an object, which the next search for a place must find among setup's objects.
  # The search starts from the locals again each time, so a table of numbers that no search can find
  # a part in was walked again by every one of them. A table of whole numbers is settled by one pass
  # of Ruby's own, over the table as it is then, so none is looked at one by one and a change is
  # never missed.
  def test_a_table_of_whole_numbers_is_not_looked_at_item_by_item
    looked_at = items_looked_at do
      tiles = Array.new(SearchNumbersLevel::SIZE) { |at| at % 7 }
      levels = Array.new(6) { SearchNumbersLevel.new }
      t = 0
      game_loop do
        t += tiles[3] + levels[0].cells[2]
        a = once { Array.new(100) { |at| at } }
        t += a[1] + levels[1].cells[2]
        b = once { Array.new(100) { |at| at } }
        t += b[2] + levels[2].cells[2]
        c = once { Array.new(100) { |at| at } }
        t += c[3] + levels[3].cells[2]
        d = once { Array.new(100) { |at| at } }
        t += d[3] + levels[4].cells[2]
        e = once { Array.new(100) { |at| at } }
        t += e[3] + levels[5].cells[1]
      end
    end

    # Seven tables of SIZE numbers are settled by a pass of Ruby's own each time, and only the small
    # tables the onces made are looked at one by one.
    assert_operator looked_at, :<, SearchNumbersLevel::SIZE,
                    "the build looked at #{looked_at} numbers one by one, for seven tables of #{SearchNumbersLevel::SIZE}"
  end

  # A table the game changes after setup is looked at again: a body put among its numbers is found.
  def test_a_table_given_a_part_after_it_was_looked_at_is_found
    agrees("changed table", reads: %i[t], passes: 3, on: COMPILER) do
      body = Struct.new(:x).new(1)
      cells = Array.new(500) { |at| at % 5 }
      a = once { Array.new(3) { |at| at } }
      cells[7] = body
      b = once { Array.new(3) { |at| at + 1 } }
      t = 0
      game_loop do
        body.x += 1
        t = body.x + a[1] + b[2] + cells[7].x
      end
    end
  end

  private

  # The items the search looks at one by one while +game+ builds: Places#scalar_part? asked of each.
  def items_looked_at(&game)
    Ractor.current[:search_items_looked_at] = 0
    trace = TracePoint.new(:call) do |point|
      next unless point.method_id == :scalar_part? && point.defined_class == VBlank::RubyCompiler::Places

      Ractor.current[:search_items_looked_at] += 1
    end
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    Ractor.current[:search_items_looked_at]
  end
end
