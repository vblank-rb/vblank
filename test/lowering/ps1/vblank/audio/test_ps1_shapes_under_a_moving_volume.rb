# frozen_string_literal: true

require "test_helper"
require "shapes_under_a_moving_volume"

class TestPS1ShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume

  private def player = :cartridge
  private def console = :ps1
  private def only = nil # its emulator mixes the voices together, and the game plays one
end
