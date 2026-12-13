# frozen_string_literal: true

require "test_helper"

# A `scene` written in another scene's block declares a scene of the game, built after the block
# that wrote it, as a `func` written there declares a routine.
class TestSceneDeclaredInAScene < Minitest::Test
  def test_a_scene_declared_in_a_scene_is_picked_by_a_hash
    game = VBlank.game("INNER", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      state = var :state, 0
      ran_menu = var :ran_menu, 0
      ran_options = var :ran_options, 0
      scene(:menu) do
        ran_menu += 1
        state = 1
        scene(:options) { ran_options += 1 }
      end
      game_loop do
        call({ 0 => :menu, 1 => :options }, number: state)
      end
    end
    ran = game_player.run(game.program, frames: 4)

    assert_equal [1, 3], [ran[:ran_menu], ran[:ran_options]]
  end
end
