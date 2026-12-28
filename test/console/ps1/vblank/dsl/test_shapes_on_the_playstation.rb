# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The shapes a place's block names, drawn on every run that plays games as the PlayStation: the
# Advance's games (test/console/gba/vblank/dsl/test_shapes_on_the_advance.rb), laid out for the
# Advance's screen, which lands at the top left of the PlayStation's bigger one.
class TestShapesOnThePlayStation < Minitest::Test
  include ShapeGames::ShapeTests
end
