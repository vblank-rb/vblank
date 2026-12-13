# frozen_string_literal: true

require "test_helper"

# A number the game has shown to be a byte (a counted loop's turn number below 256), divided or
# taken the remainder of by a number written in the game, must give what the interpreter gives for
# every byte. The Color works it as a multiply and a shift where a multiplier is exact for every
# number up to the loop's last, and by the digits of the byte where none is.
class TestByteDividedByConstant < Minitest::Test
  private def folded_answers_game(last)
    VBlank.game("BYTE DIVIDES #{last}", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :bitmap
      by3 = var :by3, 0
      by7 = var :by7, 0
      by10 = var :by10, 0
      by20 = var :by20, 0
      by100 = var :by100, 0
      by255 = var :by255, 0
      back = var :back, 0
      left3 = var :left3, 0
      left7 = var :left7, 0
      left10 = var :left10, 0
      left20 = var :left20, 0
      left60 = var :left60, 0
      left255 = var :left255, 0
      leftback = var :leftback, 0
      game_loop do
        last.times do |n|
          by3 = (by3 * 31 + n / 3) & 0xFFFFF
          by7 = (by7 * 31 + n / 7) & 0xFFFFF
          by10 = (by10 * 31 + n / 10) & 0xFFFFF
          by20 = (by20 * 31 + n / 20) & 0xFFFFF
          by100 = (by100 * 31 + n / 100) & 0xFFFFF
          by255 = (by255 * 31 + n / 255) & 0xFFFFF
          back = (back * 31 + n / -10) & 0xFFFFF
          left3 = (left3 * 31 + n % 3) & 0xFFFFF
          left7 = (left7 * 31 + n % 7) & 0xFFFFF
          left10 = (left10 * 31 + n % 10) & 0xFFFFF
          left20 = (left20 * 31 + n % 20) & 0xFFFFF
          left60 = (left60 * 31 + n % 60) & 0xFFFFF
          left255 = (left255 * 31 + n % 255) & 0xFFFFF
          leftback = (leftback * 31 + n % -10) & 0xFFFFF
        end
      end
    end
  end

  def test_every_byte_divided_and_taken_the_remainder_of_shows_what_the_interpreter_shows
    [256, 100, 84].each do |last|
      game_player.run(folded_answers_game(last).program, frames: 2)
    end
  end
end
