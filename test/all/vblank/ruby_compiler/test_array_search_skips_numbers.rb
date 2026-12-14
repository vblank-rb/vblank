# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A body the setup Array below holds beside numbers.
SearchBody = Struct.new(:x, :y)

# Arrays of numbers made outside the game, by length, so that no line of the game's setup runs once
# for each number.
SEARCH_NUMBERS = {
  10 => Array.new(10) { |at| at % 5 }.freeze,
  20_000 => Array.new(20_000) { |at| at % 5 }.freeze
}.freeze

# The compiler's search for a place (RubyCompiler::PathSearch) passes over the numbers an Array
# holds without listing each as a part, and still finds a Struct among them at its index.
class TestArraySearchSkipsNumbers < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SearchBody", "SEARCH_NUMBERS"]

  def test_a_struct_among_numbers_is_found_at_its_index
    agrees("mixed", reads: %i[t], passes: 6, on: COMPILER) do
      tiles = Array.new(300) { |at| at % 7 }
      mixed = [1, 2, SearchBody.new(3, 4), 5, SearchBody.new(6, 7)]
      other = [SearchBody.new(1, 1), 9]
      t = 0
      game_loop do
        mixed[2].x += 1
        mixed[4].y = mixed[2].x + tiles[40]
        other[0].x = mixed[4].y
        t = mixed[2].x + mixed[4].y + other[0].x + mixed[0] + mixed[3]
      end
    end
  end

  # Counts the objects a build makes, never seconds. A build holding an Array of 20,000 numbers is
  # held to a build holding ten. Measured: before the search passed over numbers, each number cost
  # two objects (about 40,000 more); after, none. The budget leaves room for noise and stays far
  # below one object for each number.
  def test_a_big_array_of_numbers_costs_no_object_for_each_number
    plain = objects_made_building(10)
    big = objects_made_building(20_000)
    assert_operator big - plain, :<=, 2_000, "20,000 numbers in setup made #{big - plain} more objects to build"
  end

  private

  def objects_made_building(count)
    build_once(count) # Warms the compiler's own caches, so what is counted is the build
    before = GC.stat(:total_allocated_objects)
    build_once(count)
    GC.stat(:total_allocated_objects) - before
  end

  def build_once(count)
    built_program do
      big = SEARCH_NUMBERS.fetch(count)
      mixed = [1, SearchBody.new(3, 4), 5]
      t = 0
      game_loop do
        mixed[1].x += 1
        t = mixed[1].x + mixed[0] + (big.empty? ? 0 : 1)
      end
    end
  end
end
