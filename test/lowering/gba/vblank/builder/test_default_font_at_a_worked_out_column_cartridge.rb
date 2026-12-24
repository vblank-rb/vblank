# frozen_string_literal: true

require "test_helper"

# The built-in letters drawn from a column the game works out, read in the emulator on the
# Advance's cartridge: the same pixels as the words written at that column, and the interpreter's.
class TestDefaultFontAtAWorkedOutColumnCartridge < Minitest::Test
  private def program_drawing(&draw)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      instance_exec(&draw)
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  private def picture_of(program, code)
    rom = VBlank::Cartridge::ROM.assemble(GBA.new.lower(program), title: "LETTERCOL", code: code, maker: "01")
    seen = assert_emulator_loads_rom(rom)
    rows = (36..56).map { |y| (36..110).map { |x| seen.pixel_gba(x, y) } }
    [seen, rows]
  end

  def test_words_at_a_worked_out_column_match_the_same_words_written
    worked = program_drawing do
      # `var`: no loop to write it in, and a plain number would be a constant.
      left = var(:left, 40)
      draw_text "HELLO 42", left, 40, :white
    end
    written = program_drawing { draw_text "HELLO 42", 40, 40, :white }

    assert_equal picture_of(written, "LTRW")[1], picture_of(worked, "LTRP")[1]
  end

  def test_a_number_at_a_worked_out_column_matches_the_same_number_written
    worked = program_drawing do
      # `var`: no loop to write it in, and plain numbers would be constants.
      left = var(:left, 40)
      count = var(:count, 307)
      draw_number count, left, 40, :white, digits: 4
    end
    written = program_drawing do
      # `var`: no loop to write it in, and a plain number would be a constant.
      count = var(:count, 307)
      draw_number count, 40, 40, :white, digits: 4
    end

    assert_equal picture_of(written, "LTNW")[1], picture_of(worked, "LTNP")[1]
  end

  def test_the_cartridge_draws_lit_pixels_for_the_words
    worked = program_drawing do
      # `var`: no loop to write it in, and a plain number would be a constant.
      left = var(:left, 40)
      draw_text "HI", left, 40, :white
    end
    rows = picture_of(worked, "LTRL")[1]

    assert rows.flatten.uniq.size > 1, "nothing was drawn at the worked-out column"
  end
  def test_words_at_a_worked_out_column_and_row_match_the_same_words_written
    worked = program_drawing do
      # `var`: no loop to write it in, and plain numbers would be constants.
      left = var(:left, 40)
      top = var(:top, 40)
      draw_text "HELLO 42", left, top, :white
    end
    written = program_drawing { draw_text "HELLO 42", 40, 40, :white }

    assert_equal picture_of(written, "LTRX")[1], picture_of(worked, "LTRY")[1]
  end
end
