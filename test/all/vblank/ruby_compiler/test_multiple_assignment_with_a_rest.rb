# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `*, last = items` and `first, *middle, last = items` on a known Array, as a library method writes
# `*, held_var = hold_background_to_box(name)`. Each is held to Ruby's answer.
class TestMultipleAssignmentWithARest < Minitest::Test
  include RubyAnswers

  ITEMS = [4, 9, 2, 7].freeze

  def test_the_last_of_a_known_array_after_an_unnamed_rest
    agrees("*, last = items", reads: %i[a b], passes: 4, on: COMPILER) do
      a = b = 0
      game_loop do
        *, last = ITEMS
        a = last
        *, tail = [1, 2, 3]
        b = tail
      end
    end
  end

  def test_a_named_rest_between_a_first_and_a_last
    agrees("first, *middle, last = items", reads: %i[a b c], passes: 4, on: COMPILER) do
      a = b = c = 0
      game_loop do
        first, *middle, last = ITEMS
        a = first
        b = middle.size
        c = last
      end
    end
  end

  def test_a_rest_that_takes_nothing
    agrees("a, *rest, z = pair", reads: %i[a b c], passes: 4, on: COMPILER) do
      a = b = c = 0
      game_loop do
        first, *rest, last = [3, 8]
        a = first
        b = rest.size
        c = last
      end
    end
  end

  # Ruby works out every value on the right and drops the ones no name takes.
  def test_more_values_than_names_are_dropped_and_fewer_are_nil
    agrees("a, b = 1, 2, 3 and a, b, c = 4, 5", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = b = c = 0
      step = 0
      game_loop do
        step += 1
        first, second = step, 2, 3
        third, fourth, fifth = 4, step
        a = first + second
        b = third + fourth
        c = fifth.nil? ? 7 : 8
      end
    end
  end

  def test_a_splat_of_an_array_on_the_right_spreads_its_items
    agrees("a, b, c = *pair, 3", reads: %i[a b c], passes: 3, on: COMPILER) do
      pair = [5, 6]
      a = b = c = 0
      game_loop do
        first, second, third = *pair, 7
        a = first
        b = second
        c = third
      end
    end
  end
end
