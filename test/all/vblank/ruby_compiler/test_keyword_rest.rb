# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods take their keywords as one Hash, `**amounts`.
class AnswerKeywordRestPart
  def initialize = @sum = 0

  def add(scale, **amounts)
    amounts.each_value { |amount| @sum += amount * scale }
    @sum
  end

  def count_of(**amounts) = amounts.size

  def beside(step:, **others) = step + others.size + (others[:extra] || 0)
end

# A part whose methods take their arguments past the named ones as one Array, `*items`.
class AnswerRestPart
  def total(first, *items) = first + items.sum
  def count_of(*items) = items.size
  def last_of(*items) = items.last
end

# A method that takes `**name` in a walked game, held to Ruby's answers.
class TestKeywordRest < Minitest::Test
  include RubyAnswers

def test_arguments_past_the_named_ones_the_game_works_out_are_its_rest
  agrees("*items given played numbers", reads: %i[total count last], passes: 3, on: COMPILER) do
    part = AnswerRestPart.new
    step = total = count = last = 0
    game_loop do
      step += 1
      total = part.total(1, step, step * 2, 4)
      count = part.count_of(step, 7)
      last = part.last_of(3, step)
    end
  end
end

  def test_keywords_a_method_does_not_name_are_its_keyword_rest
    agrees("**amounts", reads: %i[total], passes: 3, on: COMPILER) do
      part = AnswerKeywordRestPart.new
      total = 0
      game_loop { total = part.add(2, a: 1, b: 3) }
    end
  end

  def test_a_keyword_rest_with_no_keywords_given_is_empty
    agrees("an empty **amounts", reads: %i[none], passes: 2, on: COMPILER) do
      part = AnswerKeywordRestPart.new
      none = 5
      game_loop { none = part.count_of }
    end
  end

  def test_a_keyword_the_game_works_out_is_refused_naming_the_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        part = AnswerKeywordRestPart.new
        n = 1
        total = 0
        game_loop do
          n += 1
          total = part.add(2, a: n)
        end
      end
    end

    assert_match(/test_keyword_rest\.rb:\d+: `\*\*amounts` given a value the game works out/, error.message)
  end

  def test_a_named_keyword_is_taken_before_the_keyword_rest
    agrees("step: and **others", reads: %i[taken], passes: 2, on: COMPILER) do
      part = AnswerKeywordRestPart.new
      taken = 0
      game_loop { taken = part.beside(step: 10, extra: 4, other: 1) }
    end
  end
end
