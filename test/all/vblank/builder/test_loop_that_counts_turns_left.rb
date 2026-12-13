# frozen_string_literal: true

require "test_helper"

# A counted loop that nothing reads the turn number of runs the same number of turns however a
# console counts them (the Color counts the turns left down to nought). What the loop's body did
# is the same as with the turn number read, with a `break`, a `next`, or loops inside each other.
class TestLoopThatCountsTurnsLeft < Minitest::Test
  private def total_of(game)
    VBlank::IR::Backends::Reference.new.run(game.program(console: game_console), frames: 2)[:total]
  end

  def test_a_loop_that_never_reads_its_turn_number_runs_every_turn
    [1, 2, 127, 128, 300].each do |turns|
      game = VBlank.game("TURNS #{turns}", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        total = var :total, 0
        game_loop do
          total = 0
          turns.times { total += 3 }
        end
      end

      assert_equal turns * 3, total_of(game)
      game_player.run(game.program(console: game_console), frames: 2)
    end
  end

  def test_loops_inside_each_other_run_every_turn_of_each
    game = VBlank.game("TURNS NESTED", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      total = var :total, 0
      game_loop do
        total = 0
        7.times do
          3.times { total += 1 }
          total += 10
        end
      end
    end

    assert_equal 7 * 13, total_of(game)
    game_player.run(game.program(console: game_console), frames: 2)
  end

  def test_a_loop_with_a_next_or_a_break_runs_the_turns_it_should
    game = VBlank.game("TURNS JUMPS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      total = var :total, 0
      game_loop do
        total = 0
        20.times do
          next if total == 4

          total += 1
        end
        20.times do
          break if total > 9

          total += 2
        end
      end
    end

    assert_equal total_of(game), game_player.run(game.program(console: game_console), frames: 2)[:total]
  end
end
