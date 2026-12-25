# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A method that calls itself. The build walks a method where it is called, so a call that goes
# deeper by a number the game works out has no end to walk to: such a method is walked into a
# routine of its own (test_plain_ruby_answers.rb). One that ends at a number known while
# building is walked out to that depth.
class TestRecursiveMethods < Minitest::Test
  include RubyAnswers

  def test_a_recursion_to_a_depth_known_while_building_is_walked_out
    agrees("depth 4 recursion", reads: %i[total], passes: 3, on: COMPILER) do
      def triangle(n) = n.zero? ? 0 : n + triangle(n - 1)
      total = 0
      game_loop do
        total += triangle(4)
      end
    end
  end

  def test_a_recursion_to_a_depth_the_game_works_out_answers_as_ruby_does
    agrees("recursion to a played depth", reads: %i[total k], passes: 5, on: COMPILER) do
      def triangle(n) = n.zero? ? 0 : n + triangle(n - 1)
      total = 0
      k = 0
      game_loop do
        k += 1
        total += triangle(k)
      end
    end
  end

  # A recursion deeper than the walk goes is a routine too, though its depth is known.
  def test_a_recursion_to_a_known_depth_past_the_walk_s_answers_as_ruby_does
    agrees("depth 40 and depth 70", reads: %i[total], passes: 2, on: COMPILER) do
      def count_down(n) = n.zero? ? 0 : 1 + count_down(n - 1)
      total = 0
      game_loop do
        total += count_down(40) + count_down(63)
      end
    end
  end
end
