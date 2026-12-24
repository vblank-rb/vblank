# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `sum`, `min`, `max` and `minmax` of an Array of `var`s that setup made, whole or cut with `first`:
# the answer is the variables' numbers as the pass reads them.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestSumAndExtremesOfAnArrayOfVars < Minitest::Test
  include RubyAnswers

  def test_sum_of_the_whole_array_and_of_its_first_two
    agrees("many.sum", reads: %i[all two], passes: 4, on: COMPILER) do
      many = Array.new(4) { |n| var :"number_#{n}", n + 1 }
      pass = 0
      all = two = 0
      game_loop do
        pass += 1
        all = many.sum
        two = many.first(2).sum
      end
    end
  end

  def test_extremes_of_the_array_after_a_variable_changes
    agrees("many.max", reads: %i[big small both], passes: 5, on: COMPILER) do
      many = Array.new(3) { |n| var :"extreme_#{n}", n * 3 }
      big = small = 0
      both = 0
      game_loop do
        many[0] += 4
        big = many.max
        small = many.min
        both = many.minmax.last
      end
    end
  end
end
