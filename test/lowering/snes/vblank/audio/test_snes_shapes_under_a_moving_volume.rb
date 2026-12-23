# frozen_string_literal: true

require "test_helper"
require "shapes_under_a_moving_volume"

class TestSNESShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume

  private def player = :cartridge
  private def console = :snes
  private def wakes = [125, 250] # its timer's rates divide 8000 a second
  private def only = nil         # its voices go by number, and the game plays one
end
