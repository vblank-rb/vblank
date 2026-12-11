# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A local that starts nil and is given an Array in the game loop, under a test, reads as that
# Array from then on, as Ruby has it. Each case is held to Ruby's answer pass by pass.
class TestNilLocalGivenAnArray < Minitest::Test
  include RubyAnswers

  def test_an_array_given_under_a_test_stays_for_the_passes_after
    agrees("xs = [..] if m > 3", reads: %i[m], passes: 6, on: COMPILER) do
      m = 0
      xs = nil
      game_loop do
        m += 1
        xs = [10, 20] if m > 3
        m += xs.size if xs
      end
    end
  end

  def test_an_array_given_on_one_side_and_nil_on_the_other
    agrees("if / else", reads: %i[m], passes: 6, on: COMPILER) do
      m = 0
      xs = nil
      game_loop do
        m += 1
        if m > 3
          xs = [10, 20]
        else
          xs = nil
        end
        m += 100 if xs
      end
    end
  end

  def test_nil_is_asked_of_an_array_given_under_a_test
    agrees("xs.nil?, xs&.size", reads: %i[m], passes: 6, on: COMPILER) do
      m = 0
      xs = nil
      game_loop do
        m += 1
        xs = [10, 20] if m > 3
        m += 100 if xs.nil?
        m += xs&.size || 0
      end
    end
  end
end
