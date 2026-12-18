# frozen_string_literal: true

require "test_helper"

# An Array of `var`s that setup made, a place of which the game sets with `=` as it plays:
# that variable is set, as `count = 5` sets one kept in a local (`+=` is test_array_of_vars.rb).
class TestArrayOfVarsAssigned < Minitest::Test
  private def played(frames, &game)
    program = VBlank.game("VARSASSIGN", consoles: [game_console], &game).program(console: game_console)
    run = game_player
    run.run(program, frames: frames)
    run
  end

  def test_a_place_at_a_known_number_is_set
    run = played(2) do
      screen :bitmap
      vars = Array.new(2) { |n| var :"a#{n}", 0 }
      game_loop { vars[1] = 7 }
    end

    assert_equal 7, run[:a1]
    assert_equal 0, run[:a0]
  end

  def test_a_place_at_the_number_of_a_walk_is_set
    run = played(2) do
      screen :bitmap
      vars = Array.new(3) { |n| var :"b#{n}", 0 }
      game_loop { [10, 20, 30].each_with_index { |value, slot| vars[slot] = value } }
    end

    assert_equal 30, run[:b2]
    assert_equal 10, run[:b0]
  end

  def test_a_place_of_arrays_held_in_a_hash_is_set_from_another
    run = played(2) do
      screen :bitmap
      places = { from: Array.new(2) { |n| var :"c#{n}", 5 + n }, to: Array.new(2) { |n| var :"d#{n}", 0 } }
      game_loop do
        from = places.fetch(:from)
        to = places.fetch(:to)
        to[0] = from[0]
        to[1] = from[1]
      end
    end

    assert_equal 5, run[:d0]
    assert_equal 6, run[:d1]
  end
end
