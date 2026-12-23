# frozen_string_literal: true

require "test_helper"
require "shapes_under_a_moving_volume"

class TestGenesisShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume

  private def player = :cartridge
  private def console = :genesis
  private def only = nil # the game plays one voice
end
