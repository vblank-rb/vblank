# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

OrderedSpark = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = y <=> other.y
end

# Array calls the console does not run are refused saying what to write instead.
class TestArrayVerbsRefused < Minitest::Test
  include RubyAnswers

  def test_unshift_says_to_add_to_the_end
    refused("unshift", /`unshift` cannot run on the console.*`<<`/m) do
      screen :bitmap
      marks = [3, 1, 4]
      game_loop { marks.unshift(9) }
    end
  end

  def test_sort_of_an_array_the_game_changes_says_to_use_sort_bang
    refused("sort", /`sort` cannot run on the console.*`sort!`/m) do
      screen :bitmap
      marks = [3, 1, 4]
      game_loop do
        marks[0] += 1
        draw_rect_at marks.sort[0], 10, 2, 2, :white
      end
    end
  end

  def test_sort_of_numbers_the_game_works_out_says_to_use_sort_bang
    refused("sort of values", /`sort` cannot run on the console.*`sort!`/m) do
      screen :bitmap
      a = 1
      best = 0
      game_loop do
        a += 1
        best = [a, 2].sort.last
      end
    end
  end

  def test_uniq_of_numbers_the_game_works_out_says_to_use_include
    refused("uniq", /`uniq` cannot run on the console.*`include\?`/m) do
      screen :bitmap
      a = 1
      n = 0
      game_loop do
        a += 1
        n = [a, 2].uniq.size
      end
    end
  end

  def test_min_with_a_count_says_to_sort
    refused("min(2)", /`min` with a count cannot run on the console.*`sort!`/m) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      game_loop do
        sparks << OrderedSpark.new(1, 2) if sparks.size < 8
        low = sparks.min(2)
      end
    end
  end
end
