# frozen_string_literal: true

require "test_helper"
require "shape_registers_under_a_moving_volume"

class TestGBCShapesUnderAMovingVolume < Minitest::Test
  include ShapesUnderAMovingVolume
  include ShapeRegistersUnderAMovingVolume

  private def player = :cartridge
  private def console = :gbc

  # The pitch's low eight bits are written to NR13 and its high three to NR14.
  private def voice_after((pitch, duty), write)
    hardware = VBlank::Console::GBCHardware
    case write.address
    when hardware::NR11 then [pitch, (write.value >> 6) & 3]
    when hardware::NR13 then [((pitch || 0) & 0x700) | write.value, duty]
    when hardware::NR14 then [((pitch || 0) & 0xFF) | ((write.value & 7) << 8), duty]
    else [pitch, duty]
    end
  end
end
