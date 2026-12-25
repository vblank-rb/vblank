# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What the compiler walks to find out and then takes back (PerFrameVerbs#undo_to): the right side of
# `||`, or a loop walked as rounds that are all known. Nothing of such a walk may reach the game.
class TestWalksTakenBack < Minitest::Test
  include RubyAnswers

  # The loop is walked as three known rounds, taken back at the `break`, and walked again as the
  # game's. Each walk is lent the variable `stand` is done with, for `rung`.
  class Ladder
    attr_reader :total

    def initialize
      @turn = 0
      @total = 0
    end

    def climb
      @turn += 1
      stand(@turn)
      rungs(@turn)
      @total += height(@turn)
    end

    def stand(count)
      own = count + 5
      own += 1 if @turn == 2
      @total = own
      nil
    end

    def rungs(count)
      sum = 0
      3.times do |step|
        rung = count + step
        rung += 1 if @turn == 2
        break if rung == 6

        sum += rung
      end
      @total += sum
      nil
    end

    def height(count)
      own = count + 1
      own += 1 if @turn == 3
      inner = width(own)
      (own * 100) + inner
    end

    def width(count)
      own = count + 7
      own += 1 if @turn == 4
      own
    end
  end

  # A variable lent twice by one call, to the walk taken back and to the one that stays, is free
  # once when the call ends. Free twice, it would hold `own` for `height` and for `width` inside it.
  def test_a_variable_lent_in_a_walk_taken_back_is_lent_to_one_call_at_a_time
    agrees("a loop walked twice, then a call inside a call", reads: %i[total], passes: 9, on: COMPILER) do
      ladder = Ladder.new
      total = 0
      game_loop do
        ladder.climb
        total = ladder.total
      end
    end
  end

  # A test whose right sides are walked more often in the builds that know fewer bounds.
  class Finder
    FIVE = [3, 1, 4, 0, 2].freeze
    TWELVE = Array.new(12) { |i| ((i * 3) + 4) % 12 }.freeze
    MANY = Array.new(33) { |i| ((i * 7) + 2) % 33 }.freeze

    attr_reader :found

    def initialize
      @found = 0
      @turn = 0
      @other = 0
    end

    def look(place)
      five = @other % 5
      _next = FIVE[five]
      _most = MANY[(place > five ? five : place)]
      TWELVE[place] + TWELVE[place]
    end

    def step
      @found += 1 if @turn == 2 || ((@turn != @other ? @other : @other) == @turn || look(@other) != @other)
      @turn += 1
      @other += 1 if @other < 11
    end
  end

  # A variable lent to a walk taken back is free again for the walk in its place, so the calls after
  # it are lent the same ones whether or not there was such a walk, and a bound found of one in one
  # build is of the same one in the next.
  def test_a_walk_taken_back_moves_no_later_call_to_another_variable
    Thread.current[:builds] = 0
    built_program(:compiled) do
      Thread.current[:builds] += 1
      screen :bitmap
      finder = Finder.new
      game_loop do
        finder.step
        draw_rect_at finder.found % 200, 8, 1, 1, :white
      end
    end

    assert_operator Thread.current[:builds], :<=, 3
  end
end
