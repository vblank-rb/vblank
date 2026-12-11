# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct the game keeps in an Array and turns around.
ReverseSpark = Struct.new(:x, :y)

# `reverse!` on an Array the game changes: its items change places, and an object stays one object.
class TestReverseOfAnArray < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ReverseSpark"]

  def test_numbers_turned_around_each_pass
    agrees("numbers.reverse!", reads: %i[numbers first], passes: 4, on: COMPILER) do
      numbers = Array.new(capacity: 6)
      first = 0
      n = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size == 5
        numbers << n
        numbers.reverse!
        first = numbers.first
      end
    end
  end

  def test_fractions_turned_around
    agrees("fractions.reverse!", reads: %i[fractions], passes: 3, on: COMPILER) do
      fractions = [0.5, 1.5, 2.5, 3.5]
      game_loop { fractions.reverse! }
    end
  end

  def test_objects_turned_around_keep_what_is_done_to_them
    agrees("sparks.reverse!", reads: %i[sparks last_x], passes: 4, on: COMPILER) do
      sparks = Array.new(capacity: 4)
      3.times { |i| sparks << ReverseSpark.new(i, 0) }
      last_x = 0
      game_loop do
        sparks.reverse!
        sparks.first.y += 1
        last_x = sparks.last.x
      end
    end
  end

  def test_an_empty_array_turned_around
    agrees("[].reverse!", reads: %i[n], passes: 2, on: COMPILER) do
      empty = Array.new(capacity: 4)
      n = 0
      game_loop do
        empty.reverse!
        n += empty.size + 1
      end
    end
  end
end
