# frozen_string_literal: true

require "test_helper"

# `rand` of numbers the game works out, on the Advance's cartridge: the draws of the interpreter,
# each in its range with both ends drawn, in a method and in the game loop, and the stop where the
# numbers leave nothing to draw. What every run draws is in
# test/all/vblank/dsl/test_plain_ruby_answers.rb.
class TestRandOfWorkedOutNumbersCartridge < Minitest::Test
  Speeds = Data.define(:slowest, :fastest)
  SPEEDS = [Speeds.new(slowest: 2, fastest: 5), Speeds.new(slowest: 10, fastest: 14), Speeds.new(slowest: 7, fastest: 7)].freeze

  class Driver
    def initialize = @model = 0
    def pick(model) = @model = model
    def between = rand(SPEEDS[@model].slowest..SPEEDS[@model].fastest)
    def below = rand(SPEEDS[@model].fastest)

    def short_of_the_end
      low = SPEEDS[@model].slowest
      rand(low...(SPEEDS[@model].fastest + 1))
    end
  end

  class Emptying
    def initialize(numbers)
      @numbers = numbers
      @turn = 0
    end

    def draw
      drawn = rand(5..@numbers[@turn])
      @turn = 1
      drawn
    end
  end

  private def built(&block) = VBlank.game("RANGES", consoles: %i[gba], &block).program(console: :gba)

  private def cartridge(program, frames:)
    require_emulator!
    rom = VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: "RANGES")
    VBlank::Diagnostics::Verifier.new(rom, frames: frames, vars: rom.var_addresses)
  end

  # Records, for each of SPEEDS, the lowest and the highest number each way of drawing gave, and the
  # sum of every draw. A game calls #note with the ways it draws, then does nothing more.
  class Tallies
    attr_reader :lowest, :highest, :sum

    def initialize
      @lowest = [99, 99, 99, 99, 99, 99, 99, 99, 99]
      @highest = [-1, -1, -1, -1, -1, -1, -1, -1, -1]
      @sum = 0
    end

    # +way+ is 0 from low to high, 1 from low to short of the end and 2 below a number.
    def note(way, turn, drawn)
      at = (way * 3) + turn
      @lowest[at] = drawn if drawn < @lowest[at]
      @highest[at] = drawn if drawn > @highest[at]
      @sum += drawn
    end
  end

  # The games draw in their first three passes, one for each of SPEEDS, and then change nothing.
  # A pass of this many draws can take several frames of the console, so the cartridge is run far
  # past the third before its numbers are read.
  CARTRIDGE_FRAMES = 120

  private def assert_draws_in_range(program)
    played = game_player.run(program, frames: 8)
    v = cartridge(program, frames: CARTRIDGE_FRAMES)

    assert_nil v.went_wrong
    assert_equal [2, 10, 7, 2, 10, 7, 0, 0, 0], v.list(:tallies_lowest), "the lowest number each way drew for each of SPEEDS"
    assert_equal [5, 14, 7, 5, 14, 7, 4, 13, 6], v.list(:tallies_highest), "the highest number each way drew for each of SPEEDS"
    assert_equal played[:sum], v.var(:sum), "the cartridge draws the numbers the interpreter draws"
  end

  def test_draws_in_a_method_are_in_the_range_and_reach_both_ends
    assert_draws_in_range(built do
      screen :bitmap
      driver = Driver.new
      tallies = Tallies.new
      turn = sum = 0
      game_loop do
        if turn < 3
          driver.pick(turn)
          90.times do
            tallies.note(0, turn, driver.between)
            tallies.note(1, turn, driver.short_of_the_end)
            tallies.note(2, turn, driver.below)
          end
          turn += 1
          sum = tallies.sum
        end
      end
    end)
  end

  def test_draws_in_the_loop_are_in_the_range_and_reach_both_ends
    assert_draws_in_range(built do
      screen :bitmap
      tallies = Tallies.new
      turn = sum = 0
      game_loop do
        if turn < 3
          90.times do
            tallies.note(0, turn, rand(SPEEDS[turn].slowest..SPEEDS[turn].fastest))
            tallies.note(1, turn, rand(SPEEDS[turn].slowest...(SPEEDS[turn].fastest + 1)))
            tallies.note(2, turn, rand(SPEEDS[turn].fastest))
          end
          turn += 1
          sum = tallies.sum
        end
      end
    end)
  end

  def test_the_game_stops_where_the_numbers_leave_nothing_to_draw
    program = built do
      screen :bitmap
      emptying = Emptying.new([9, 3])
      passes = out = 0
      game_loop do
        passes += 1
        out = emptying.draw if out < 100
      end
    end
    v = cartridge(program, frames: 10)

    assert_match(/`rand` was given 3, which it does not take/, v.went_wrong)
    assert_equal 2, v.var(:passes), "the second pass stopped at its draw"
  end
end
