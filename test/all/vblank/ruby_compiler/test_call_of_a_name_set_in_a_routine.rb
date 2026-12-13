# frozen_string_literal: true

require "test_helper"

# `call mode` runs a func for each Symbol `mode` can hold, among them those that only the body of
# another routine gives it: :over below is written nowhere but in :playing's body.
class TestCallOfANameSetInARoutine < Minitest::Test
  def test_a_name_given_only_in_a_routines_body_is_run
    game = VBlank.game("SETINFUNC", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      ran = var :ran, 0
      mode = :title
      func(:title) { mode = :playing }
      func(:playing) { mode = :over }
      func(:over) { ran = 99 }
      game_loop { call mode }
    end

    assert_equal 99, game_player.run(game.program, frames: 8)[:ran]
  end

  def test_a_scene_name_given_only_in_a_scenes_body_is_run
    game = VBlank.game("SETINSCENE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      ran = var :ran, 0
      mode = :title
      scene(:title) { mode = :playing }
      scene(:playing) { mode = :over }
      scene(:over) { ran = 99 }
      game_loop { call mode }
    end

    assert_equal 99, game_player.run(game.program, frames: 8)[:ran]
  end
end
