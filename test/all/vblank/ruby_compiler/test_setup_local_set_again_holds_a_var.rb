# frozen_string_literal: true

require "test_helper"

# A local of setup that holds a `var` and is given a number or a worked-out number again
# changes that variable, as plain Ruby assignment does in game code (`x = y`, `x += n`): the name
# keeps holding the variable, and the variable keeps the new number.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestSetupLocalSetAgainHoldsAVar < Minitest::Test
  private def reading(*names, &game)
    program = VBlank.game("REVAR", consoles: [game_console], &game).program(console: game_console)
    run = game_player
    run.run(program, frames: 2)
    names.map { |name| run[name] }
  end

  def test_a_var_given_a_number_again_holds_it
    assert_equal [5], reading(:x) {
      screen :bitmap
      x = var :x, 0
      x = 5
      game_loop { x += 0 }
    }
  end

  def test_a_var_given_a_worked_out_number_again_holds_it
    assert_equal [4], reading(:y) {
      screen :bitmap
      other = var :other, 3
      y = var :y, 0
      y = other + 1
      game_loop { other += 0 }
    }
  end

  def test_a_var_given_a_number_in_a_block_that_setup_runs_holds_it
    assert_equal [6], reading(:count) {
      screen :bitmap
      count = var :count, 0
      3.times { count = count + 2 }
      game_loop { count += 0 }
    }
  end
end
