# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `def` written in the game block is a method of the game's own: called from the game loop with
# a number the game works out, it answers as Ruby does.
class TestMethodWrittenInTheGameBlock < Minitest::Test
  include RubyAnswers

  def test_a_method_written_in_the_game_block_is_called_with_a_played_number
    agrees("def in the game block", reads: %i[total at], passes: 4, on: COMPILER) do
      def bump(number) = number + 3

      total = 0
      at = 0
      game_loop do
        at += 1
        total += bump(at)
      end
    end
  end

  def test_a_method_written_in_the_game_block_answers_the_number_it_is_handed
    player = played_game(3, :compiled) do
      def step(number) = number + 2

      at = var :at, 0
      game_loop { at = step(at) }
    end

    assert_equal 6, player[:at]
  end
end
