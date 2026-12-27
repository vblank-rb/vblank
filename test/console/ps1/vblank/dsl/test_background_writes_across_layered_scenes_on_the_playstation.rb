# frozen_string_literal: true

require "test_helper"
require "layered_scene_write_tests"

# Writes to the background of a scene that is down, on the PlayStation,
# whose scenes can show two layers
# (LayeredSceneWriteTests in test/layered_scene_write_tests.rb).
class TestBackgroundWritesAcrossLayeredScenesOnThePlayStation < Minitest::Test
  include LayeredSceneWriteTests
end
