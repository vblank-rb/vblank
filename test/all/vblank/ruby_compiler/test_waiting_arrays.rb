# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

WaitingItem = Struct.new(:x, :hp, keyword_init: true)

# A second class the game keeps in an Array, which needs its own room, found after the first one's.
WaitingExtra = Struct.new(:x, keyword_init: true)

# An object that holds an empty Array of WaitingItem, walked before anything adds one.
class WaitingShelf
  attr_reader :total

  def initialize(capacity)
    @waiting = Array.new(capacity: capacity)
    @kept = Array.new(capacity: 16)
    @total = 0
    @n = 0
  end

  def admit
    @waiting.each { |made| @kept << WaitingItem.new(x: made.x, hp: made.hp) }
    @waiting.clear
  end

  def add
    @n += 1
    @waiting << WaitingItem.new(x: @n, hp: 2)
  end

  def sum
    @total = 0
    @kept.each { |item| @total += item.x }
  end
end

class TestWaitingArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "WaitingItem", "WaitingShelf", "WaitingExtra"]

  # Several shelves in an Array, each walked in a counted loop before any line adds to one.
  def test_shelves_walked_before_any_add
    agrees("shelves", reads: %i[t n], passes: 5, on: COMPILER) do
      shelves = [WaitingShelf.new(4), WaitingShelf.new(4), WaitingShelf.new(2)]
      extras = Array.new(capacity: 8)
      t = 0
      n = 0
      game_loop do
        3.times { |at| shelves[at].admit }
        shelves[0].add
        3.times { |at| shelves[at].sum }
        extras << WaitingExtra.new(x: 1)
        n = extras.size
        t = shelves[0].total
      end
    end
  end

  # The same, walked by `each`, with the add in a func called by name.
  def test_shelves_walked_by_each_with_add_in_a_func
    agrees("each", reads: %i[t], passes: 5, on: COMPILER) do
      shelves = [WaitingShelf.new(4), WaitingShelf.new(3)]
      t = 0
      func(:feed) { shelves[1].add }
      game_loop do
        shelves.each(&:admit)
        call :feed
        shelves.each(&:sum)
        t = shelves[1].total
      end
    end
  end
end
