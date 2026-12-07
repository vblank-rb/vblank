# frozen_string_literal: true

require "test_helper"
require "console/gba/vblank/ruby_compiler/test_light_shapes_on_the_advance"

# A light's `shape` built by the plain Ruby compiler, on the PlayStation, which has a light too.
class TestLightShapesOnThePlaystation < Minitest::Test
  include LightShapeTests
end
