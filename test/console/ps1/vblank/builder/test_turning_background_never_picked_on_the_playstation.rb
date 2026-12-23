# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_scene_backgrounds"

# A background turned or resized in a scene the game never picks is on no screen on PlayStation too.
class TestTurningBackgroundNeverPickedOnThePlayStation < Minitest::Test
  include SceneBackgroundGames

  def test_a_resized_background_in_a_scene_never_picked_is_on_no_screen
    prog = a_resized_background_in_a_scene_never_picked

    assert_equal RED, game_player.run(prog, frames: 4).screen.pixel(*MIDDLE)
  end

  def test_a_turned_background_in_a_scene_never_picked_is_on_no_screen
    prog = a_turned_background_in_a_scene_never_picked

    assert_equal RED, game_player.run(prog, frames: 4).screen.pixel(*MIDDLE)
  end
end
