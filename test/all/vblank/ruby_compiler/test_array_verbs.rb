# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

OrderedSpark = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = y <=> other.y
end

# Array calls that make a new Array or move items, held to Ruby's answers, and the one the console
# does not run, refused saying what to write.
class TestArrayVerbs < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "OrderedSpark"]

  def test_unshift_puts_the_item_first
    agrees("marks.unshift", reads: %i[marks first last], passes: 5) do
      marks = Array.new(capacity: 6)
      first = last = 0
      n = 0
      game_loop do
        n += 1
        marks.clear if marks.size >= 4
        marks.unshift(n * 3)
        marks << n
        first = marks.first
        last = marks.last
      end
    end
  end

  def test_sort_of_an_array_the_game_changes
    agrees("marks.sort", reads: %i[marks low high], passes: 6) do
      marks = Array.new(capacity: 6)
      low = high = 0
      n = 5
      game_loop do
        n = (n * 7 + 3) % 11
        marks.clear if marks.size == 5
        marks << n
        ordered = marks.sort
        low = ordered.first
        high = ordered.last
      end
    end
  end

  def test_sort_of_numbers_the_game_works_out
    agrees("[a, 2].sort", reads: %i[best worst], passes: 4) do
      a = 1
      best = worst = 0
      game_loop do
        a += 2
        best = [a, 2, a - 5].sort.last
        worst = [a, 2, a - 5].sort.first
      end
    end
  end

  def test_uniq_of_numbers_the_game_works_out
    agrees("[a, 2, a].uniq", reads: %i[n total], passes: 5) do
      a = 1
      n = total = 0
      game_loop do
        a += 1
        a = 1 if a > 3
        kept = [a, 2, a, 2, 3].uniq
        n = kept.size
        total = kept.sum
      end
    end
  end

  def test_uniq_of_an_array_the_game_changes
    agrees("marks.uniq", reads: %i[n first last], passes: 6) do
      marks = Array.new(capacity: 8)
      n = first = last = 0
      step = 0
      game_loop do
        step += 1
        marks.clear if marks.size == 6
        marks << (step * step) % 4
        once = marks.uniq
        n = once.size
        first = once.first
        last = once.last
      end
    end
  end

  def test_min_and_max_with_a_count
    agrees("marks.min(2)", reads: %i[low high many], passes: 6) do
      marks = Array.new(capacity: 8)
      low = high = many = 0
      n = 4
      game_loop do
        n = (n * 5 + 1) % 13
        marks.clear if marks.size == 6
        marks << n
        low = marks.min(2).sum
        high = marks.max(2).first
        many = marks.min(9).size
      end
    end
  end

  def test_fill_sets_every_item
    agrees("marks.fill", reads: %i[marks total], passes: 4) do
      marks = Array.new(capacity: 6)
      total = 0
      n = 0
      game_loop do
        n += 1
        marks << n if marks.size < 4
        marks.fill(n)
        total += marks.sum
      end
    end
  end

  def test_min_with_a_count_of_objects_says_to_sort
    refused("min(2) of objects", /`min` with a count cannot run on the console.*`sort!`/m) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      game_loop do
        sparks << OrderedSpark.new(1, 2) if sparks.size < 8
        low = sparks.min(2)
      end
    end
  end
end
