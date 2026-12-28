# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The shapes a place's block names, drawn on every run that plays games as the Advance. The
# PlayStation's twin is test/console/ps1/vblank/dsl/test_shapes_on_the_playstation.rb.
class TestShapesOnTheAdvance < Minitest::Test
  include ShapeGames::ShapeTests
end
