# frozen_string_literal: true

require "test_helper"

# An Array of `var`s that setup made. A place of it written in the game is that variable,
# so `vars[at] += 1` changes the variable as `count += 1` does on one kept in a local.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestArrayOfVars < Minitest::Test
  private def played(frames, &game)
    program = VBlank.game("VARSARR", consoles: [game_console], &game).program(console: game_console)
    run = game_player
    run.run(program, frames: frames)
    run
  end

  def test_a_place_counted_from_the_end_is_changed_each_pass
    run = played(4) do
      screen :bitmap
      vars = Array.new(3) { |n| var :"v#{n}", 10 * n }
      game_loop { vars[-1] += 1 }
    end

    assert_equal 24, run[:v2], "the last var, 20 and a pass each"
    assert_equal 10, run[:v1], "the one beside it stays"
  end

  def test_a_walk_of_more_vars_than_a_loop_can_name_changes_each_one
    run = played(3) do
      screen :bitmap
      vars = Array.new(200) { |n| var :"x#{n}", n }
      game_loop { vars.each_index { |at| vars[at] += 2 } }
    end

    assert_equal 6, run[:x0], "two a pass for three passes"
    assert_equal 205, run[:x199]
  end

  def test_a_place_in_a_counted_loop_is_changed_each_round
    run = played(3) do
      screen :bitmap
      vars = Array.new(2) { |n| var :"w#{n}", 0 }
      game_loop { 5.times { vars[0] += 2 } }
    end

    assert_equal 30, run[:w0]
    assert_equal 0, run[:w1]
  end
end
