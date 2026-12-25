# frozen_string_literal: true

require "test_helper"
require "stringio"

# A pick written on a verb's line, on the Advance's cartridge: what only the cartridge can stop
# on, and what the line costs.
class TestPicksOnAVerbLineCartridge < Minitest::Test
  private def built(&body)
    VBlank.game("PICK LINE", consoles: %i[gba], &body).build_rom(out: StringIO.new, err: StringIO.new, profile: false)
  end

  # The interpreter needs no memory laid out for the String the line makes, so only the cartridge
  # stops on one that is read before it is made.
  def test_a_colour_picked_on_a_line_that_draws_a_string_of_a_number
    rom = built do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        clear_screen :black
        draw_text "S#{n}", 8, 8, n > 4 ? :red : :white
      end
    end
    emulator = assert_emulator_loads_rom(rom, frames: 30)
    drawn = (8...16).flat_map { |y| (8...32).map { |x| emulator.pixel(x, y) } }.uniq

    assert_equal 2, drawn.size, "the text must be drawn, in one colour, on black"
  end

  # A verb that takes a number the game works out takes each pick as that number: one line of code,
  # not one for each pair of values.
  def test_two_picks_of_eight_values_on_a_line_cost_what_the_locals_cost
    on_the_line = built do
      screen :bitmap
      k = 0
      j = 0
      game_loop do
        k = (k + 1) & 7
        j = (j + 3) & 7
        fill_rect (case k when 0 then 3 when 1 then 11 when 2 then 27 when 3 then 40 when 4 then 52 when 5 then 66 when 6 then 71 else 90 end),
                  (case j when 0 then 5 when 1 then 14 when 2 then 23 when 3 then 37 when 4 then 49 when 5 then 61 when 6 then 77 else 88 end),
                  2, 2, :white
      end
    end
    kept = built do
      screen :bitmap
      k = 0
      j = 0
      game_loop do
        k = (k + 1) & 7
        j = (j + 3) & 7
        x = case k when 0 then 3 when 1 then 11 when 2 then 27 when 3 then 40 when 4 then 52 when 5 then 66 when 6 then 71 else 90 end
        y = case j when 0 then 5 when 1 then 14 when 2 then 23 when 3 then 37 when 4 then 49 when 5 then 61 when 6 then 77 else 88 end
        fill_rect x, y, 2, 2, :white
      end
    end

    assert_operator on_the_line.size, :<=, kept.size
  end
end
