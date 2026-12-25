# frozen_string_literal: true

require "test_helper"

# A scene picked by a variable declared with its scene's name (`var :mode, :title`), then set to
# other scene names, runs the scene the variable names each pass.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestSceneNamedByVar < Minitest::Test
  private def two_scenes
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      title_passes = 0
      play_passes = 0
      ticks = 0
      mode = var :mode, :title
      scene(:title) { title_passes += 1 }
      scene(:play) { play_passes += 1 }
      game_loop do
        ticks += 1
        mode = :play if ticks == 6
        mode = :title if ticks == 12
        call mode
      end
    end
    b.finalize_program
    b.program
  end

  def test_the_scene_the_variable_names_runs_each_pass
    played = game_player.run(two_scenes, frames: 20)

    assert_equal 14, played.var(:title_passes), "the title ran on passes 1 to 5 and 12 to 20"
    assert_equal 6, played.var(:play_passes), "play ran on passes 6 to 11"
  end
end
