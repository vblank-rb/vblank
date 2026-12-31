# frozen_string_literal: true

require "test_helper"
require "stringio"

# A Struct the game keeps two of in an Array.
AgainPoint = Struct.new(:x, :y)

# A Struct that holds an Array.
AgainHolding = Struct.new(:items)

# `start_over` puts back the fields of the Structs in an Array of the part, on the Advance's
# cartridge: read off the screen, where the game draws the second one.
class TestStartOverOfObjectsInAnArrayCartridge < Minitest::Test
  # The game stopped after +last+ passes, with the second Struct's `y` drawn as a red box ten
  # pixels down for each one it holds.
  private def built(last)
    VBlank.build("AGAIN", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      passes = 0
      part :play
      list = [AgainPoint.new(1, 2), AgainPoint.new(3, 4)]
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        clear_screen :black
        draw_rect_at list[1].x * 10, list[1].y * 10, 4, 4, :red
        halt if passes == last
      end
    end
  end

  # As #built, with the number in an Array a pushed Struct holds.
  private def built_with_an_array_in_a_struct(last)
    VBlank.build("AGAIN", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      passes = 0
      list = []
      part :play
      list << AgainHolding.new([3])
      game_loop do
        list[0].items[0] += 1
        passes += 1
        start_over :play if passes == 3
        clear_screen :black
        draw_rect_at 30, list[0].items[0] * 10, 4, 4, :red
        halt if passes == last
      end
    end
  end

  private def rows_drawn
    (1..6).map do |last|
      v = assert_emulator_loads_rom(yield(last), frames: 20)
      (0..15).select { |y| v.red?(31, (y * 10) + 1) }
    end
  end

  def test_an_array_in_a_pushed_struct_is_drawn_where_setup_put_it_after_start_over
    assert_equal [[4], [5], [3], [4], [5], [6]], rows_drawn { |last| built_with_an_array_in_a_struct(last) }
  end

  def test_the_second_struct_is_drawn_where_setup_put_it_after_start_over
    drawn = (1..6).map do |last|
      v = assert_emulator_loads_rom(built(last), frames: 20)
      (0..15).select { |y| v.red?(31, (y * 10) + 1) }
    end

    assert_equal [[5], [6], [4], [5], [6], [7]], drawn
  end
end
