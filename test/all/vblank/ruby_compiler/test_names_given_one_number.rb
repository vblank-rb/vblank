# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Two names given one number by `x = y = 0` are two variables, held to Ruby's own answers.
class TestNamesGivenOneNumber < Minitest::Test
  include RubyAnswers

  def test_a_chain_of_assignments_makes_two_variables
    agrees("x = y = 0", reads: %i[x y], passes: 3) do
      x = y = 0
      game_loop do
        x += 1
        y += 2
      end
    end
  end

  def test_three_names_in_a_chain
    agrees("x = y = z = 5", reads: %i[x y z], passes: 3) do
      x = y = z = 5
      game_loop do
        x += 1
        y += 2
        z += 3
      end
    end
  end

  def test_a_chain_inside_the_loop
    agrees("x = y = k", reads: %i[x y], passes: 4) do
      k = 0
      x = 0
      y = 0
      game_loop do
        k += 1
        x = y = k
        y += 10
      end
    end
  end
end
