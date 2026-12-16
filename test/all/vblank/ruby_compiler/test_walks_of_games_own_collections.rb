# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds an Array and includes Enumerable, whose `each` hands the Array's own, written
# with a named block, a block that yields, and a bare `&`.
class FloorsStore
  include Enumerable

  def initialize(*floors) = @floors = floors

  def each(&) = @floors.each(&)
end

# The same part with `each` written as a method that yields.
class YieldingFloorsStore
  include Enumerable

  def initialize(*floors) = @floors = floors

  def each
    @floors.each { |floor| yield floor }
  end
end

# The same part with `each` forwarding a named block.
class NamedBlockFloorsStore
  include Enumerable

  def initialize(*floors) = @floors = floors

  def each(&block) = @floors.each(&block)
end

# What the methods Enumerable gives a part of the game's own do: as Ruby does.
class TestWalksOfGamesOwnCollections < Minitest::Test
  include RubyAnswers

  def test_each_with_index_of_a_part_that_includes_enumerable
    agrees("each_with_index on an Enumerable part", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      floors = FloorsStore.new(10, 20, 30)
      game_loop do
        n += 1
        total = 0
        floors.each_with_index { |floor, at| total += (floor * (at + 1)) + n }
      end
    end
  end

  # More sprites than a walk is written out for are read where the walk is, each at its place.
  def test_each_with_index_over_many_sprites_moves_each_one
    agrees("each_with_index over eighty sprites", reads: %i[t last_y], passes: 3, on: COMPILER) do
      image(:dot, "#" => :red) { Array.new(8, "########").join("\n") }
      things = Array.new(80) { |i| sprite :dot, at: [8 + ((i % 16) * 16), 8 + ((i / 16) * 20)] }
      t = 0
      last_y = 0
      game_loop do
        t += 1
        things.each_with_index do |thing, i|
          thing.x = 8 + ((i % 16) * 16) + (t & 7)
          thing.y = 8 + ((i / 16) * 20)
          last_y = thing.y
        end
      end
    end
  end

  def test_each_of_the_three_ways_to_write_each
    agrees("each", reads: %i[a b c], passes: 2, on: COMPILER) do
      a = b = c = 0
      game_loop do
        a = b = c = 0
        FloorsStore.new(1, 2, 3).each { |floor| a += floor }
        YieldingFloorsStore.new(1, 2, 3).each { |floor| b += floor * 2 }
        NamedBlockFloorsStore.new(1, 2, 3).each { |floor| c += floor * 3 }
      end
    end
  end

  def test_methods_of_enumerable_with_a_block
    agrees("map count find", reads: %i[mapped counted found], passes: 3, on: COMPILER) do
      mapped = counted = found = 0
      n = 0
      floors = YieldingFloorsStore.new(10, 20, 30)
      game_loop do
        n += 1
        mapped = floors.map { |floor| floor + n }.sum
        counted = floors.count { |floor| floor > 15 }
        found = floors.find { |floor| floor > 15 }
      end
    end
  end

  def test_methods_of_enumerable_with_no_block
    agrees("to_a sum min first", reads: %i[listed total least head], passes: 2, on: COMPILER) do
      listed = total = least = head = 0
      floors = FloorsStore.new(10, 20, 30)
      game_loop do
        listed = floors.to_a.size
        total = floors.sum
        least = floors.min
        head = floors.first
      end
    end
  end

  def test_any_of_a_part_with_a_named_block
    agrees("any", reads: %i[any], passes: 2, on: COMPILER) do
      any = 0
      floors = NamedBlockFloorsStore.new(10, 20, 30)
      game_loop { any = 1 if floors.any? { |floor| floor > 25 } }
    end
  end
  def test_methods_of_enumerable_given_an_argument
    agrees("include? count(x)", reads: %i[has many], passes: 2, on: COMPILER) do
      has = many = 0
      floors = YieldingFloorsStore.new(10, 20, 20)
      game_loop do
        has = 1 if floors.include?(20)
        many = floors.count(20)
      end
    end
  end
end
