# frozen_string_literal: true

require "test_helper"
require "shape_registers_under_a_moving_volume"

class TestGBAShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume
  include ShapeRegistersUnderAMovingVolume

  private def player = :cartridge

  private def voice_after((pitch, duty), write)
    case write.address
    when VBlank::Console::Hardware::REG_SOUND1CNT_X then [write.value & 0x7FF, duty]
    when VBlank::Console::Hardware::REG_SOUND1CNT_H then [pitch, (write.value >> 6) & 3]
    else [pitch, duty]
    end
  end
end
