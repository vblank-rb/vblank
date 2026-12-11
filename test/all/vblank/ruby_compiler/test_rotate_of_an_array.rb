# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct the game keeps in an Array and turns.
RotateSpark = Struct.new(:x, :y)

# `rotate!` on an Array the game changes: the items move one place along, the first to the end
# (or the last to the front, given -1), and an object stays one object.
class TestRotateOfAnArray < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "RotateSpark"]

  def test_numbers_turned_each_pass
    agrees("numbers.rotate!", reads: %i[numbers first last], passes: 8) do
      numbers = Array.new(capacity: 6)
      first = last = 0
      n = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size == 4
        numbers << n
        numbers.rotate!
        first = numbers.first
        last = numbers.last
      end
    end
  end

  def test_numbers_turned_back_by_one
    agrees("numbers.rotate!(-1), rotate!(1)", reads: %i[numbers a b], passes: 5) do
      numbers = [1, 2, 3, 4]
      a = b = 0
      game_loop do
        numbers.rotate!(-1)
        a = numbers[0]
        numbers.rotate!(1)
        numbers.rotate!(1)
        b = numbers[0]
      end
    end
  end

  def test_one_item_and_none_turned
    agrees("lone.rotate!", reads: %i[lone n], passes: 3) do
      lone = Array.new(capacity: 3)
      lone << 7
      empty = Array.new(capacity: 3)
      n = 0
      game_loop do
        lone.rotate!
        empty.rotate!
        n += lone.size + empty.size
      end
    end
  end

  def test_objects_turned_keep_what_is_done_to_them
    agrees("sparks.rotate!", reads: %i[sparks first_x], passes: 5) do
      sparks = Array.new(capacity: 4)
      3.times { |i| sparks << RotateSpark.new(i, 0) }
      first_x = 0
      game_loop do
        sparks.rotate!
        sparks.first.y += 1
        first_x = sparks.first.x
      end
    end
  end

  def test_numbers_turned_by_any_count
    agrees("numbers.rotate!(n)", reads: %i[numbers first last], passes: 9) do
      numbers = Array.new(capacity: 6)
      first = last = 0
      n = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size == 5
        numbers << n
        numbers.rotate!(7)
        numbers.rotate!(-9)
        numbers.rotate!(n)
        numbers.rotate!(0 - n * 2)
        first = numbers.first
        last = numbers.last
      end
    end
  end

  def test_items_that_may_be_nil_turned_and_reversed
    agrees("marks.rotate!, marks.reverse! with nil", reads: %i[a b c d], passes: 8) do
      marks = Array.new(capacity: 5)
      a = b = c = d = 0
      n = 0
      game_loop do
        n += 1
        marks.clear if marks.size == 5
        marks << (n.odd? ? nil : n)
        marks.rotate!(2) if n > 3
        marks.reverse! if n.even?
        a = marks.first.nil? ? -1 : marks.first
        b = marks.last.nil? ? -1 : marks.last
        c = marks.count(nil)
        d = marks.size > 2 && marks[1].nil? ? 1 : 0
      end
    end
  end
end
