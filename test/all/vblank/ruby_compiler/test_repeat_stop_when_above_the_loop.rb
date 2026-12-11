# frozen_string_literal: true

require "test_helper"

# A `repeat` written above `game_loop` runs once, as the game starts, and its `stop_when:` is
# asked on every turn of it. A number the loop changes must be read as the loop plays, not as
# setup held it before the loop began.
class TestRepeatStopWhenAboveTheLoop < Minitest::Test
  private def played(&game)
    program = VBlank.game("STOPWHEN", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    run = game_player
    run.run(program, frames: 3)
    run
  end

  def test_a_stop_asked_of_the_number_the_loop_changes_stops_where_it_is_met
    run = played do
      screen :bitmap
      total = 0
      limit = var :limit, 3
      repeat(9, stop_when: total > limit) { total += 1 }
      game_loop { halt }
    end

    assert_equal 4, run[:total], "the loop stops on the turn after the number passes the limit"
  end

  def test_a_stop_joining_two_tests_reads_the_number_as_it_changes
    run = played do
      screen :bitmap
      total = 0
      other = var :other, 100
      repeat(9, stop_when: (total > 7) | (other < 0)) { total += 1 }
      game_loop { halt }
    end

    assert_equal 8, run[:total]
  end
end
