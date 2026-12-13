# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose `each` counts the values it yields.
class CountingFloors
  include Enumerable

  def initialize
    @floors = [3, 8, 1, 9]
    @asked = 0
  end

  attr_reader :asked

  def each
    @floors.each do |floor|
      @asked += 1
      yield floor
    end
  end
end

# Ruby runs a method of Enumerable inside the part's `each` and stops `each` where the method is
# done. A part whose `each` changes something is refused for those methods, not answered with the
# `each` run to its end.
class TestPartEachThatChangesThings < Minitest::Test
  include RubyAnswers

  def test_find_of_a_part_whose_each_counts_is_refused
    refused("find", /whose `each` changes something as it runs/, on: :compiled) do
      found = 0
      floors = CountingFloors.new
      game_loop { found = floors.find { |floor| floor > 5 } }
    end
  end

  def test_first_of_a_part_whose_each_counts_is_refused
    refused("first", /whose `each` changes something as it runs/, on: :compiled) do
      found = 0
      floors = CountingFloors.new
      game_loop { found = floors.first }
    end
  end

  def test_any_of_a_part_whose_each_counts_is_refused
    refused("any", /whose `each` changes something as it runs/, on: :compiled) do
      found = 0
      floors = CountingFloors.new
      game_loop { found = 1 if floors.any? { |floor| floor == 3 } }
    end
  end

  def test_map_of_a_part_whose_each_counts_is_refused
    refused("map", /whose `each` changes something as it runs/, on: :compiled) do
      found = 0
      floors = CountingFloors.new
      game_loop { found = floors.map { |floor| (floor * 100) + floors.asked }.sum }
    end
  end

  def test_include_of_a_part_whose_each_counts_is_refused
    refused("include", /whose `each` changes something as it runs/, on: :compiled) do
      found = 0
      floors = CountingFloors.new
      game_loop { found = 1 if floors.include?(8) }
    end
  end
end
