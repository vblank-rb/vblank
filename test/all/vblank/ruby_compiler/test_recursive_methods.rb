# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A method that calls itself. The build walks a method where it is called, so a call that goes
# deeper by a number the game works out has no end to walk to. One that ends at a number known
# while building is walked out to that depth.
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

  def test_a_recursion_to_a_depth_the_game_works_out_is_refused_naming_the_line
    refused("recursion to a played depth", /A method that calls itself, or calls more than 64 deep/,
            on: :compiled) do
      def triangle(n) = n.zero? ? 0 : n + triangle(n - 1)
      total = 0
      k = 0
      game_loop do
        k += 1
        total += triangle(k)
      end
    end
  end
end
