# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_scene_backgrounds"

# A scene class's background bent beside the game's own background: two backgrounds at one time,
# which the Advance shows and the Color (one background at a time) cannot. What a scene's
# backgrounds do, asked of every run, is in test/all/vblank/builder/test_scene_backgrounds.rb.
class TestSceneBackgroundNeverPickedOnTheAdvance < Minitest::Test
  include Differential
  include SceneBackgroundGames

  def test_a_bend_of_a_background_in_a_scene_never_picked_bends_nothing
    prog = a_bent_background_in_a_scene_never_picked

    assert_equal RED, game_player.run(prog, frames: 4).screen.pixel(*MIDDLE)
    assert_backends_agree(prog, frames: [4], name: "SCNBENT")
  end

  def test_a_resized_background_in_a_scene_never_picked_is_on_no_screen
    prog = a_resized_background_in_a_scene_never_picked

    assert_equal RED, game_player.run(prog, frames: 4).screen.pixel(*MIDDLE)
    assert_backends_agree(prog, frames: [4], name: "SCNSIZE")
  end

  def test_a_turned_background_in_a_scene_never_picked_is_on_no_screen
    prog = a_turned_background_in_a_scene_never_picked

    assert_equal RED, game_player.run(prog, frames: 4).screen.pixel(*MIDDLE)
    assert_backends_agree(prog, frames: [4], name: "SCNTURN")
  end
end
