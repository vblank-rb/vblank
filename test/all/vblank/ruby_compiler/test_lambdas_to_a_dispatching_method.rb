# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A floor that says what is in a cell by calling the lambda the caller gave for it.
class DispatchFloor
  DOOR = 10
  PUSH = 20

  def dispatch_cell(cell, door: nil, pushwall: nil, wall: nil)
    if pushwall.nil? && wall.nil?
      door.call if cell >= DOOR && cell < PUSH
      return
    end

    rest = lambda do
      if wall
        if cell >= DOOR
          door.call
        else
          wall.call
        end
      elsif cell >= DOOR
        door.call
      end
    end

    if pushwall.nil?
      rest.call if cell < PUSH
    elsif cell >= PUSH
      pushwall.call
    else
      rest.call
    end
  end
end

# A part that writes its fields from the lambdas it hands to the floor, as a game's rays do.
class CellWalker
  attr_reader :hit, :slot, :clear

  def initialize(floor)
    @floor = floor
    @hit = 0
    @slot = 0
    @clear = 1
    @pushwall_cell = true
  end

  def meet(cell)
    @floor.dispatch_cell(cell, pushwall: -> { @hit = 3 }, door: -> { @hit = 2 }, wall: lambda {
      @hit = 1
      @slot = cell - 1
    })
  end

  def walk_line(cell)
    @floor.dispatch_cell(cell, door: lambda {
      @slot = cell + 1
      @clear = 0 if @slot > 12
    }, pushwall: (lambda {
      @slot = cell + 2
      @clear = 0 if @slot == 25
    } if @pushwall_cell), wall: -> { @clear = 0 })
  end

  def walkable(cell)
    @floor.dispatch_cell(cell, pushwall: lambda {
      @slot = cell
      @clear = 5 if @slot != 21
    }, door: lambda {
      @slot = cell * 2
      @clear = 7 if @slot > 20
    })
  end
end

# Lambdas handed to a method of a part as keywords, which the part calls where its cell says so.
class TestLambdasToADispatchingMethod < Minitest::Test
  include RubyAnswers

  def test_lambdas_written_with_braces_over_lines_and_arrows
    agrees("meet cells", reads: %i[hit slot], passes: 8) do
      hit = slot = 0
      cell = 0
      walker = CellWalker.new(DispatchFloor.new)
      game_loop do
        cell += 3
        walker.meet(cell)
        hit = walker.hit
        slot = walker.slot
      end
    end
  end

  def test_a_lambda_kept_only_where_a_field_is_set
    agrees("walk a line", reads: %i[clear slot], passes: 8) do
      clear = slot = 0
      cell = 0
      walker = CellWalker.new(DispatchFloor.new)
      game_loop do
        cell += 3
        walker.walk_line(cell)
        clear = walker.clear
        slot = walker.slot
      end
    end
  end

  def test_lambdas_for_two_of_three_keywords
    agrees("walkable", reads: %i[clear slot], passes: 8) do
      clear = slot = 0
      cell = 0
      walker = CellWalker.new(DispatchFloor.new)
      game_loop do
        cell += 3
        walker.walkable(cell)
        clear = walker.clear
        slot = walker.slot
      end
    end
  end
end
