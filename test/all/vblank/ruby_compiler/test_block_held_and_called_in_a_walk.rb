# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The floors of a game: a part with an `each` of its own, as a game's list of floors is.
class FloorList
  include Enumerable

  def initialize(floors) = @floors = floors

  def each(&) = @floors.each(&)
end

# A part that runs the block it was given once for the floor being played, as a game does for each
# of its floors.
class FloorSettler
  def initialize(floors, floor) = (@floors = floors; @floor = floor)

  def on_each_floor(&settle)
    @floors.each_with_index do |floor, n|
      settle.call(floor, n) if @floors.count == 1 || @floor == n
    end
  end
end

# A block held by name and called inside a block given to a walk.
class TestBlockHeldAndCalledInAWalk < Minitest::Test
  include RubyAnswers

  def test_a_block_parameter_called_inside_a_walk_of_the_parts_own_array
    agrees("settle in each_with_index", reads: %i[total picked], passes: 3) do
      total = picked = 0
      settler = FloorSettler.new([10, 20, 30], 1)
      game_loop do
        settler.on_each_floor do |floor, n|
          total += floor
          picked = n
        end
      end
    end
  end

  def test_a_block_parameter_called_inside_a_walk_of_a_part_with_an_each
    agrees("settle in each_with_index of a part", reads: %i[total picked], passes: 3) do
      total = picked = 0
      settler = FloorSettler.new(FloorList.new([10, 20, 30]), 1)
      game_loop do
        settler.on_each_floor do |floor, n|
          total += floor
          picked = n
        end
      end
    end
  end
end
