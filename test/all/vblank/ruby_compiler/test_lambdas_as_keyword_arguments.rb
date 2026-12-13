# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods take a lambda as a keyword argument and call it.
class LambdaTaker
  def apply(value, by:) = by.call(value)

  def apply_given(value, how) = how.call(value)

  def twice(value, first:, second: ->(x) { x + 1 }) = second.call(first.call(value))
end

# A lambda made in per-frame code and handed on by keyword: as Ruby does.
class TestLambdasAsKeywordArguments < Minitest::Test
  include RubyAnswers

  def test_a_lambda_made_in_the_frame_handed_by_keyword
    agrees("lambda by keyword", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      taker = LambdaTaker.new
      game_loop do
        n += 1
        add = ->(x) { x + n }
        total = taker.apply(5, by: add)
      end
    end
  end

  def test_two_lambdas_by_keyword_one_a_default
    agrees("lambdas by keyword", reads: %i[total other], passes: 3, on: COMPILER) do
      total = other = 0
      n = 0
      taker = LambdaTaker.new
      game_loop do
        n += 1
        total = taker.twice(5, first: ->(x) { x * n })
        other = taker.twice(5, first: ->(x) { x + n }, second: ->(x) { x - 1 })
      end
    end
  end
  def test_a_lambda_handed_by_position
    agrees("lambda by position", reads: %i[total other], passes: 3, on: COMPILER) do
      total = other = 0
      n = 0
      taker = LambdaTaker.new
      game_loop do
        n += 1
        triple = ->(x) { x * 3 + n }
        total = taker.apply_given(2, triple)
        other = taker.apply_given(n, ->(x) { x - 1 })
      end
    end
  end
end
