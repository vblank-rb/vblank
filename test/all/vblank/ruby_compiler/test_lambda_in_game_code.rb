# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `lambda` written in game code, made and called as Ruby does: in the loop, at the top of the
# game, with keywords, defaults and a block of its own, one that makes a routine with `func`, and
# one that gives another lambda.
class TestLambdaInGameCode < Minitest::Test
  include RubyAnswers

  def test_a_lambda_made_in_the_loop_and_called_there
    agrees("add = lambda do |x| ... end", reads: %i[a], passes: 4, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        add = lambda do |x|
          a += x
        end
        add.call(n)
      end
    end
  end

  def test_a_lambda_with_keywords_defaults_and_lambdas_handed_to_it
    agrees("play = lambda do |base, plus: 1, then_do: nil| ... end", reads: %i[a b], passes: 4, on: COMPILER) do
      a = b = 0
      play = lambda do |base, plus: 1, then_do: nil|
        a += base + plus
        then_do&.call
      end
      game_loop do
        play.call(2)
        play.call(3, plus: 10, then_do: -> { b += 1 })
      end
    end
  end

  def test_a_lambda_with_a_block_of_its_own_that_makes_a_routine_with_func
    agrees("declare = lambda do |piece, &body| func(...) ... end", reads: %i[a], passes: 3, on: COMPILER) do
      a = 0
      declare = lambda do |piece, &body|
        func(:"routine_#{piece}", &body)
        -> { call :"routine_#{piece}" }
      end
      step = declare.call(:step) { a += 2 }
      bump = declare.call(:bump) { a += 10 }
      game_loop do
        step.call
        bump.call
      end
    end
  end

  def test_a_lambda_without_parameters_that_calls_others
    agrees("redraw = lambda do ... end", reads: %i[a], passes: 3, on: COMPILER) do
      a = 0
      steps = [-> { a += 1 }, -> { a += 10 }]
      redraw = lambda do
        steps.each(&:call)
        a += 100
      end
      game_loop { redraw.call }
    end
  end

  def test_a_lambda_made_in_the_loop_takes_keywords_defaults_and_a_lambda_handed_to_it
    agrees("play = lambda do |base, plus: 1, then_do: nil| ... end", reads: %i[a b], passes: 4, on: COMPILER) do
      n = 0
      a = b = 0
      game_loop do
        n += 1
        play = lambda do |base, plus: 1, then_do: nil|
          a += base + plus
          then_do&.call
        end
        play.call(n)
        play.call(n, plus: 10, then_do: -> { b += 1 })
      end
    end
  end

  def test_a_keyword_a_lambda_does_not_take_stops_the_build_in_rubys_words
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled) do
        a = 0
        game_loop do
          add = lambda { |x, plus: 0| a += x + plus }
          add.call(1, extra: 2)
        end
      end
    end

    assert_match(/unknown keyword: :extra/, error.message)
  end
end
