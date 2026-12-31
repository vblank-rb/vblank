# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

UnshiftedPoint = Struct.new(:x, :y)

# Array calls that make a new Array or move items, held to Ruby's answers, and the one the console
# does not run, refused saying what to write.
class TestArrayVerbs < Minitest::Test
  include RubyAnswers

  # The Array is empty until this line, so no line above says that it holds objects.
  def test_unshift_of_an_object_into_an_empty_array_says_what_to_write
    refused("points.unshift(UnshiftedPoint.new(...))", /add to the end with `<<`/) do
      points = []
      game_loop do
        points.unshift(UnshiftedPoint.new(1, 2))
      end
    end
  end

  def test_prepend_of_an_object_into_an_empty_array_says_what_to_write
    refused("points.prepend(UnshiftedPoint.new(...))", /add to the end with `<<`/) do
      points = []
      game_loop do
        points.prepend(UnshiftedPoint.new(1, 2))
      end
    end
  end

  # `<<` of an object is refused too in an Array of numbers, so the refusal does not say to use it.
  def test_unshift_of_an_object_into_an_array_of_numbers_does_not_say_to_add_it
    error = assert_raises(VBlank::BuildError) do
      built_program do
        numbers = [1, 2]
        game_loop do
          numbers.unshift(UnshiftedPoint.new(1, 2))
        end
      end
    end

    assert_match(/holds whole numbers, then is given an UnshiftedPoint/, error.message)
    refute_match(/<</, error.message)
  end

  def test_unshift_of_an_object_into_an_array_the_pass_makes_says_where_to_make_it
    refused("points = [] in game_loop, then points.unshift(...)", /make the Array above `game_loop`/) do
      game_loop do
        points = []
        points.unshift(UnshiftedPoint.new(1, 2))
      end
    end
  end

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
end
