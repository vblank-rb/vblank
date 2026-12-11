# frozen_string_literal: true

require "test_helper"

# A game is built again from the start each time it is asked for, and what setup keeps outside its
# build is put back first (OutsideState). A local of the method that holds the game, set after the
# game's block, is none of setup's: its block never names it.
class TestOutsideLocalSetAfterTheGame < Minitest::Test
  def test_a_local_the_method_sets_after_the_game_is_left_as_it_was_set
    game = VBlank.game("AFTER", consoles: %i[gba]) do
      screen :bitmap
      game_loop { clear_screen :black }
    end
    later = :unset
    first = game.program(console: :gba)
    later = :set_after_the_first_build
    second = game.checked_program(err: nil)

    assert_equal :set_after_the_first_build, later
    assert_equal first.walk.count, second.walk.count, "the second build is of the same game"
  end
end
