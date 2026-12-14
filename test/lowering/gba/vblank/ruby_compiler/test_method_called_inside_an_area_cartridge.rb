# frozen_string_literal: true

require "test_helper"
require "stringio"
require "all/vblank/ruby_compiler/test_method_called_inside_an_area"

# The Advance's cartridge for test/all/vblank/ruby_compiler/test_method_called_inside_an_area.rb.
# The cartridge keeps an area in the code of each shape, so a long method the compiler made a
# routine of must carry the area of the call it was lifted from.
class TestMethodCalledInsideAnAreaCartridge < Minitest::Test
  private def cartridge_calling_paint(inside_an_area:)
    VBlank.build("AREAPAINT", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      painter = AreaPainter.new(self)
      game_loop do
        clear_screen :black
        if inside_an_area
          inside(20, 20, 40, 30) { painter.paint }
        else
          painter.paint
        end
      end
    end
  end

  def test_the_cartridge_clips_a_method_called_inside_an_area
    v = assert_emulator_loads_rom(cartridge_calling_paint(inside_an_area: true), frames: 4)

    assert v.red?(30, 30), "the fill inside the area"
    refute v.red?(10, 10), "nothing left of the area"
    refute v.red?(70, 30), "nothing past the right edge"
    refute v.red?(30, 60), "nothing past the bottom edge"
  end

  def test_the_cartridge_draws_the_same_method_in_full_outside_any_area
    v = assert_emulator_loads_rom(cartridge_calling_paint(inside_an_area: false), frames: 4)

    assert v.red?(10, 10)
    assert v.red?(70, 30)
    assert v.red?(30, 60)
  end
end
