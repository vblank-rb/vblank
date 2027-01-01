# frozen_string_literal: true

require "test_helper"

# A `repeat` played in the game loop asks its `stop_when:` on every turn. A test that reads an
# Array the game changes, at a place the loop moves, must read the item of that turn, as Ruby
# does, and not the one at the line where the `repeat` starts.
class TestRepeatStopWhenReadsAnArray < Minitest::Test
  private def played(&game)
    program = VBlank.game("STOPARR", consoles: [game_console], &game).program(console: game_console)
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

  # The read keeps a check that its place has an item, made again with the read on every turn.
  def test_a_stop_asked_of_an_item_used_as_a_number_reads_the_item_of_each_turn
    run = played do
      screen :bitmap
      xs = [3, 2, 0, 9, 9, 9, 9, 9]
      n = 0
      k = 0
      game_loop do
        xs[7] = 9 if pressed(:a)
        n = 0
        k = 0
        repeat(8, stop_when: xs[k] < 1) { n += 1; k += 1 }
        halt
      end
    end

    assert_equal 2, run[:n]
  end

  # The check is of the turn's place, not the first one: a place that leaves the Array on a later
  # turn stops the game there.
  def test_a_stop_asked_of_a_place_that_leaves_the_array_stops_the_game
    stopped = assert_raises(VBlank::IR::ProgramError) do
      played do
        screen :bitmap
        xs = [3, 2, 5]
        n = 0
        k = 0
        game_loop do
          xs[2] = 5 if pressed(:a)
          n = 0
          k = 0
          repeat(8, stop_when: xs[k] < 1) { n += 1; k += 1 }
          halt
        end
      end
    end

    assert_match(/has no such item/, stopped.message)
  end
end
