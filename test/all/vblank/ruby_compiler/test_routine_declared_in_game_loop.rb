# frozen_string_literal: true

require "test_helper"

# A `func`, `once_a_frame` or `each_pass` written in the game loop is built after the block that
# wrote it, and the local of setup it changes is the same one the loop changes.
class TestRoutineDeclaredInGameLoop < Minitest::Test
  private def played(frames, &game)
    program = VBlank.game("INLOOP", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    run = game_player
    run.run(program, frames: frames)
    run
  end

  def test_once_a_frame_counts_down_what_the_loop_set
    run = played(6) do
      screen :bitmap
      phase = var :phase, 0
      tally = var :tally, 0
      game_loop do
        if phase == 0
          tally = 40
          phase = 1
        else
          once_a_frame do
            tally -= 1 if tally.positive?
          end
        end
      end
    end

    assert_equal 1, run[:phase]
    assert_equal 35, run[:tally]
  end

  def test_func_changes_what_the_loop_set
    run = played(4) do
      screen :bitmap
      phase = var :phase, 0
      tally = var :tally, 0
      game_loop do
        func(:down) { tally -= 1 }
        if phase == 0
          tally = 40
          phase = 1
        else
          call :down
        end
      end
    end

    assert_equal 37, run[:tally]
  end
end
