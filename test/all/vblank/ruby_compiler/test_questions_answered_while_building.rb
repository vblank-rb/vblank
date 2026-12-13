# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Where everything a question asks is known while the game is built, Ruby answers it once then.
class TestQuestionsAnsweredWhileBuilding < Minitest::Test
  include RubyAnswers

  FLOORS = [10, 20, 30].freeze

  def test_select_of_an_array_written_in_the_loop
    agrees("select literal", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      game_loop { total = [10, 20, 30].select { |floor| floor > 15 }.sum }
    end
  end

  def test_questions_of_an_array_setup_made_and_of_a_constant
    agrees("setup array and constant", reads: %i[a b c d], passes: 2, on: COMPILER) do
      a = b = c = d = 0
      floors = [10, 20, 30]
      game_loop do
        a = floors.select { |floor| floor > 15 }.size
        b = FLOORS.reject { |floor| floor > 15 }.size
        c = FLOORS.sort_by { |floor| -floor }.first
        d = floors.inject(0) { |sum, floor| sum + floor }
      end
    end
  end

  def test_to_a_of_an_array_gives_the_array
    agrees("to_a", reads: %i[size], passes: 2, on: COMPILER) do
      size = 0
      game_loop { size = FLOORS.to_a.size }
    end
  end

  def test_a_block_that_uses_something_the_game_works_out_is_refused
    refused("select by a played number", /uses something the game works out/, on: :compiled) do
      total = 0
      n = 0
      game_loop do
        n += 1
        total = [10, 20, 30].select { |floor| floor > n }.sum
      end
    end
  end
end
