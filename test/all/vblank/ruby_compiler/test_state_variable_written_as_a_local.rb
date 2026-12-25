# frozen_string_literal: true

require "test_helper"

# A `var` given a Symbol holds one of the game's state names. A game writes it as it writes any
# `var`: `state = :over`, and reads it as `state == :over`.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestStateVariableWrittenAsALocal < Minitest::Test
  def test_a_var_holding_a_state_name_is_written_and_read_as_a_local
    game = VBlank.game("STATEVAR", consoles: [game_console]) do
      screen :tiled, backdrop: :black
      state = var :state, :playing
      over_seen = 0
      game_loop do
        state = :over if pressed(:a)
        over_seen += 1 if state == :over
      end
    end
    player = game_player
    player.hold(:a)
    player.run(game.program(console: game_console), frames: 4)

    assert_operator player[:over_seen], :>=, 2
  end
end
