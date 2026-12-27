# frozen_string_literal: true

require "test_helper"
require "layered_scene_write_tests"

# Writes to the background of a scene that is down, on the Super Nintendo,
# whose scenes can show two layers
# (LayeredSceneWriteTests in test/layered_scene_write_tests.rb).
class TestBackgroundWritesAcrossLayeredScenesOnTheSuperNintendo < Minitest::Test
  include LayeredSceneWriteTests
end
