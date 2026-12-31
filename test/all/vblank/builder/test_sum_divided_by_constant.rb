# frozen_string_literal: true

require "test_helper"

# A sum the game works out (`n * 3`), divided or taken the remainder of by a number written in the
# game. Where the build proves the sum is never negative the divide is written the quick way, and
# where it can be negative Ruby's rounding down is kept. Each answer is held to Ruby's own, worked
# out here, since the interpreter plays the same program the console does.
class TestSumDividedByConstant < Minitest::Test
  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze
  TURNS = 300
  KEPT = 0xFFFFF

  private def answers_game
    VBlank.game("SUM DIVIDES", consoles: CONSOLES) do
      screen :bitmap
      up = 0
      up_left = 0
      beside = 0
      beside_left = 0
      down = 0
      down_left = 0
      game_loop do
        up = 0
        up_left = 0
        beside = 0
        beside_left = 0
        down = 0
        down_left = 0
        TURNS.times do |n|
          place = n * 3
          up = (up * 31 + place / 20) & KEPT
          up_left = (up_left * 31 + place % 20) & KEPT
          past = n + 598
          beside = (beside * 31 + past / 20) & KEPT
          beside_left = (beside_left * 31 + past % 20) & KEPT
          below = n - 45
          down = (down * 31 + below / 20) & KEPT
          down_left = (down_left * 31 + below % 20) & KEPT
        end
      end
    end
  end

  private def folded(numbers) = numbers.reduce(0) { |all, number| ((all * 31) + yield(number)) & KEPT }

  # Every number from 0 to 897 by threes, every one from 598 to 897, and every one from -45 to 254:
  # 0, both sides of each multiple of 20, the top of each range, and numbers below 0.
  def test_a_sum_divided_and_taken_the_remainder_of_answers_as_ruby_does
    player = game_player
    player.run(answers_game.program(console: VBlank::Testing.console), frames: 2)

    { up: (0..897).step(3), beside: 598..897, down: -45..254 }.each do |name, numbers|
      assert_equal folded(numbers) { |number| number / 20 }, player[name], "#{name}: divided by 20"
      assert_equal folded(numbers) { |number| number % 20 }, player[:"#{name}_left"], "#{name}: the remainder by 20"
    end
  end

  # Halves of the numbers asked, one a pass, so that a wrong answer is named.
  HALVES = [0, 9, 10, 11, 19, 20, 21, 439, 440, 441, 448].freeze

  private def one_a_pass_game
    VBlank.game("ONE DIVIDE", consoles: CONSOLES) do
      screen :bitmap
      halves = [0, 9, 10, 11, 19, 20, 21, 439, 440, 441, 448]
      passes = 0
      half = 0
      quotient = 0
      left = 0
      negative = 0
      negative_left = 0
      game_loop do
        half = halves[passes % 11]
        quotient = (half * 2 + 1) / 20
        left = (half * 2 + 1) % 20
        negative = (-7 - half) / 20
        negative_left = (-7 - half) % 20
        passes += 1
      end
    end
  end

  def test_the_numbers_beside_a_multiple_at_the_ends_and_below_0_answer_as_ruby_does
    player = game_player
    seen = {}
    player.each_vblank { seen[player[:half]] = %i[quotient left negative negative_left].map { |name| player[name] } if player[:passes].positive? }
    player.run(one_a_pass_game.program(console: VBlank::Testing.console), frames: HALVES.length + 4)

    wanted = HALVES.to_h { |half| [half, [((half * 2) + 1) / 20, ((half * 2) + 1) % 20, (-7 - half) / 20, (-7 - half) % 20]] }
    assert_equal [0, 1, -1, 13], wanted.fetch(0)
    assert_equal wanted, seen
  end
end
