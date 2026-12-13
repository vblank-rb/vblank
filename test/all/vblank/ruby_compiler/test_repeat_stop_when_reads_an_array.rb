# frozen_string_literal: true

require "test_helper"

# A `repeat` played in the game loop asks its `stop_when:` on every turn. A test that reads an
# Array the game changes, at a place the loop moves, must read the item of that turn, as Ruby
# does, and not the one at the line where the `repeat` starts.
class TestRepeatStopWhenReadsAnArray < Minitest::Test
  private def played(&game)
    program = VBlank.game("STOPARR", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    run = game_player
    run.run(program, frames: 3)
    run
  end

  def test_a_stop_asked_of_an_array_item_at_the_turn_stops_where_it_is_met
    run = played do
      screen :bitmap
      xs = [3, 2, 0, 9, 9, 9, 9, 9]
      n = 0
      k = 0
      game_loop do
        xs[7] = 9 if pressed(:a)
        n = 0
        k = 0
        repeat(8, stop_when: xs[k] == 0) { n += 1; k += 1 }
        halt
      end
    end

    assert_equal 2, run[:n]
  end
end
