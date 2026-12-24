# frozen_string_literal: true

require "test_helper"

# A `var` line written in a routine, or a scene, makes the variable once as the game starts, and
# the name it is given is that variable: `steps += 1` changes it on every pass.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestVarLineInARoutine < Minitest::Test
  private def played(frames, &game)
    program = VBlank.game("VARINFUNC", consoles: [game_console], &game).program(console: game_console)
    run = game_player
    run.run(program, frames: frames)
    run
  end

  def test_a_name_given_by_a_var_line_in_a_func_is_changed_each_pass
    run = played(3) do
      screen :bitmap
      func :step do
        steps = var :steps, 5
        steps += 2
      end
      game_loop { call :step }
    end

    assert_equal 11, run[:steps]
  end

  def test_a_name_given_a_copy_of_it_leaves_the_variable_as_it_was
    run = played(3) do
      screen :bitmap
      func :step do
        steps = var :steps, 5
        again = steps
        again += 2
      end
      game_loop { call :step }
    end

    assert_equal 5, run[:steps]
  end
end
