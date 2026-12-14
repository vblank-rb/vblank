# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A whole number the game knows while building, held to ends of which the game works out one.
class TestClampOfAKnownNumber < Minitest::Test
  include RubyAnswers

  def test_a_known_number_is_clamped_to_a_low_end_the_game_works_out
    agrees("9.clamp(a, 20)", reads: %i[kept], passes: 14, on: COMPILER) do
      a = 3
      kept = 0
      game_loop do
        a += 1
        kept = 9.clamp(a, 20)
      end
    end
  end

  def test_a_known_number_is_clamped_to_a_high_end_the_game_works_out
    agrees("30.clamp(1, a)", reads: %i[kept], passes: 6, on: COMPILER) do
      a = 3
      kept = 0
      game_loop do
        a += 7
        kept = 30.clamp(1, a)
      end
    end
  end
end
