# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds an Array and includes Enumerable, whose `each` hands the Array's own.
class FloorsStore
  include Enumerable

  def initialize(*floors) = @floors = floors

  def each
    @floors.each { |floor| yield floor }
  end
end

# What `each_with_index` does on a part of the game's own that includes Enumerable: as Ruby does.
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
end
