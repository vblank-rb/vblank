# frozen_string_literal: true

require_relative "test_helper"

# Core.picture_colors on pictures no cartridge would draw: every pixel a different random colour,
# so a pixel read from the wrong place, or a colour worked out wrongly, cannot hide behind a
# neighbour of the same colour. The answer is worked out here a pixel at a time from the bytes:
# the top-left pixel of each square bsnes drew, its red, green and blue cut to five bits each.
class TestPictureColors < Minitest::Test
  def test_a_picture_drawn_at_twice_the_size_takes_each_squares_top_left_pixel
    assert_converted_like_by_hand(512, 448)
  end

  def test_a_picture_drawn_at_the_consoles_size_takes_every_pixel
    assert_converted_like_by_hand(256, 224)
  end

  # A picture of one colour has one distinct square, so what is made for it is the lists and the
  # pattern that reads it. The pattern is 224 rows long: made again for each picture it was 450 or so
  # small Strings a changed frame, and made once for a size it makes none.
  def test_a_second_picture_of_the_same_size_makes_no_new_pattern
    buffer = "\x10\x20\x30\x00".b * (512 * 448)
    RubySNESEmulator::Core.picture_colors(buffer, 512, 448)
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    colors = RubySNESEmulator::Core.picture_colors(buffer, 512, 448)
    made = GC.stat(:total_allocated_objects) - before
    GC.enable

    assert_equal [(0x30 >> 3) | ((0x20 >> 3) << 5) | ((0x10 >> 3) << 10)], colors.uniq
    assert_operator made, :<, 50, "the pattern of the picture was made again"
  end

  private def assert_converted_like_by_hand(drawn_width, drawn_height)
    buffer = Random.new(drawn_width).bytes(drawn_width * drawn_height * 4)
    across = drawn_width / RubySNESEmulator::Core::WIDTH
    down = drawn_height / RubySNESEmulator::Core::HEIGHT
    expected = (0...RubySNESEmulator::Core::HEIGHT).flat_map do |y|
      (0...RubySNESEmulator::Core::WIDTH).map do |x|
        at = ((y * down * drawn_width) + (x * across)) * 4
        blue, green, red = buffer.byteslice(at, 3).bytes
        (red >> 3) | ((green >> 3) << 5) | ((blue >> 3) << 10)
      end
    end

    assert_equal expected, RubySNESEmulator::Core.picture_colors(buffer, drawn_width, drawn_height)
  end
end
