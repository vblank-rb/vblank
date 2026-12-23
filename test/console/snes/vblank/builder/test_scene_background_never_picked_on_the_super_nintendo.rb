# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_scene_backgrounds"

# A background on no screen asks nothing of the Super Nintendo build. A run that plays a game skips
# one the build refuses, so these build it and fail on the refusal.
class TestSceneBackgroundNeverPickedOnTheSuperNintendo < Minitest::Test
  include SceneBackgroundGames

  private def assert_build_makes(program)
    assert VBlank::IR::Backends::SNES.new.build(program.copy.tap { |built| built.console = :snes })
  end

  def test_a_long_background_in_a_scene_never_picked_is_not_refused
    assert_build_makes(a_long_background_in_a_scene_never_picked)
  end

  def test_a_background_of_big_tiles_in_a_scene_never_picked_is_not_refused
    assert_build_makes(big_tiles_in_a_scene_never_picked)
  end
end
