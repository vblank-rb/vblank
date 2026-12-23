# frozen_string_literal: true

require "test_helper"
require "shapes_under_a_moving_volume"

class TestGBCShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume

  private def player = :cartridge
  private def console = :gbc
end
