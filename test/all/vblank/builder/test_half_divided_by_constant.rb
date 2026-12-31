# frozen_string_literal: true

require "test_helper"

# A number the game has shown to be two bytes (a counted loop's turn number from 256 to 65535),
# divided or taken the remainder of by a number written in the game, must give what the interpreter
# gives for every such number. The Color works it as a multiply and a shift in a 24-bit sum, where
# a multiplier is exact for every number up to the loop's last.
class TestHalfDividedByConstant < Minitest::Test
  private def folded_answers_game(last)
    VBlank.game("HALF DIVIDES #{last}", consoles: [game_console]) do
      screen :bitmap
      by3 = 0
      by7 = 0
      by20 = 0
      by100 = 0
      by255 = 0
      left3 = 0
      left7 = 0
      left20 = 0
      left100 = 0
      left255 = 0
      game_loop do
        last.times do |n|
          by3 = (by3 * 31 + n / 3) & 0xFFFFF
          by7 = (by7 * 31 + n / 7) & 0xFFFFF
          by20 = (by20 * 31 + n / 20) & 0xFFFFF
          by100 = (by100 * 31 + n / 100) & 0xFFFFF
          by255 = (by255 * 31 + n / 255) & 0xFFFFF
          left3 = (left3 * 31 + n % 3) & 0xFFFFF
          left7 = (left7 * 31 + n % 7) & 0xFFFFF
          left20 = (left20 * 31 + n % 20) & 0xFFFFF
          left100 = (left100 * 31 + n % 100) & 0xFFFFF
          left255 = (left255 * 31 + n % 255) & 0xFFFFF
        end
      end
    end
  end

  def test_every_two_byte_number_divided_and_taken_the_remainder_of_shows_what_the_interpreter_shows
    [360, 1000, 4000].each do |last|
      game_player.run(folded_answers_game(last).program(console: game_console), frames: 2)
    end
  end
end
