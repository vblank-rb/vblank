# frozen_string_literal: true

require "test_helper"

# A `func` written inside a scene's body is the scene's own routine: the scene calls it by name.
class TestFuncInAScene < Minitest::Test
  def test_a_func_written_in_a_scene_runs_when_the_scene_calls_it
    game = VBlank.game("SCENEFUNC", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled, backdrop: :black
      mode = var :mode, :level
      tally = var :tally, 0
      scene :level do
        func(:count_up) { tally += 1 }
        call :count_up if held(:a)
      end
      game_loop { call mode }
    end
    player = game_player
    player.hold(:a)
    player.run(game.program(console: game_console), frames: 4)

    assert_operator player[:tally], :>=, 2
  end
end
