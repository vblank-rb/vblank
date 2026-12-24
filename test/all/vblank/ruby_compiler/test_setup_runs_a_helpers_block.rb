# frozen_string_literal: true

require "test_helper"

# A game's setup runs a Proc a helper made, with `instance_exec`: what its lines do to a `var`
# line's number is what the game block's own lines do, so `x += 100` starts the variable at 200.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestSetupRunsAHelpersBlock < Minitest::Test
  private def started(&helper)
    game = VBlank.game("HELPER", consoles: [game_console]) do
      screen :bitmap
      instance_exec(&helper)
      game_loop { halt }
    end
    game_player.run(game.program, frames: 3)
  end

  def test_a_number_added_to_a_var_in_the_helpers_block_starts_the_variable_there
    run = started do
      x = var :x, 100
      x += 100
    end

    assert_equal 200, run[:x]
  end

  def test_instance_eval_of_the_helpers_block_does_the_same
    helper = proc do
      y = var :y, 5
      y = 9
    end
    game = VBlank.game("HELPER2", consoles: [game_console]) do
      screen :bitmap
      instance_eval(&helper)
      game_loop { halt }
    end

    assert_equal 9, game_player.run(game.program, frames: 3)[:y]
  end
end
