# frozen_string_literal: true

require "test_helper"

# What the built-in letters cost in the cartridge when drawn at a column the game works out, on a
# bitmap screen: the font's tables and one shared routine, and then close to nothing a word.
#
# The numbers are `IR::Backends::GBA#lower(program).bytesize` of a bitmap game that draws the words
# and loops, measured 2026-12-13 (an empty game is 328 bytes):
#
#   one word of 11 letters at a worked-out column      2907
#   the same word at a written column                 2784
#   ten different words at a worked-out column         3315
#   the same ten words at written columns             14632
#   a 4-digit number at a worked-out column            3140
#   the same number at a written column                1226
#   that word and that number, both worked out        3375
#
# A letter picture per letter (a blit each) cost 11632 bytes for the one word, so the cost of a word
# is the table it keeps its codes in, and not its letters.
class TestDefaultFontAtAWorkedOutColumnCost < Minitest::Test
  WORDS = %w[HELLO WORLD VICTORY EPISODE KILLS TREASURE SECRETS SCORE LEVEL BONUS].freeze

  # What one word, and then nine more, may add to the cartridge. Measured: 2579 over an empty game,
  # and 408 for the nine.
  ONE_WORD_BYTES = 2650
  NINE_MORE_WORDS_BYTES = 420

  # A number adds its digits' routine to the font's tables (measured: 468 over the word's).
  NUMBER_AFTER_WORDS_BYTES = 480

  private def bytes_of(&draw)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      instance_exec(&draw)
      game_loop { wait_vblank }
    end
    builder.finalize_program
    GBA.new.lower(builder.program).bytesize
  end

  def test_one_word_costs_the_font_tables_and_a_routine
    empty = bytes_of {}
    # `var`: a plain number here is a constant, and the write that keeps one adds bytes this
    # test counts.
    worked = bytes_of { left = var(:left, 4); draw_text "HELLO WORLD", left, 40, :white }

    assert_operator worked - empty, :<=, ONE_WORD_BYTES
  end

  def test_nine_more_words_cost_little_more_than_one
    # `var`: a plain number here is a constant, and the write that keeps one adds bytes this
    # test counts.
    one = bytes_of { left = var(:left, 4); draw_text WORDS.first, left, 10, :white }
    ten = bytes_of do
      # `var`: a plain number here is a constant, and the write that keeps one adds bytes this
      # test counts.
      left = var(:left, 4)
      WORDS.each_with_index { |word, at| draw_text word, left, 10 + (at * 10), :white }
    end

    assert_operator ten - one, :<=, NINE_MORE_WORDS_BYTES
  end

  def test_a_number_beside_words_costs_a_routine_and_no_second_font
    # `var`: a plain number here is a constant, and the write that keeps one adds bytes this
    # test counts.
    words = bytes_of { left = var(:left, 4); draw_text "HELLO WORLD", left, 40, :white }
    both = bytes_of do
      # `var`: plain numbers here are constants, and the writes that keep them add bytes this
      # test counts.
      left = var(:left, 4)
      count = var(:count, 4)
      draw_text "HELLO WORLD", left, 40, :white
      draw_number count, left, 10, :white, digits: 4
    end

    assert_operator both - words, :<=, NUMBER_AFTER_WORDS_BYTES
  end

  # A column written in the program builds as it did before there was a worked-out one, with
  # none of the shared routine or table.
  def test_a_written_column_builds_the_same_bytes_as_before
    assert_equal 2784, bytes_of { draw_text "HELLO WORLD", 40, 40, :white }
    assert_equal 14_632, bytes_of { WORDS.each_with_index { |word, at| draw_text word, 10, 10 + (at * 10), :white } }
    # `var`: a plain number here is a constant, and the write that keeps one adds bytes this
    # test counts.
    assert_equal 1226, bytes_of { count = var(:count, 4); draw_number count, 10, 10, :white, digits: 4 }
  end
  # A row the game works out is stored where a written one is, so it adds one store: measured
  # 2026-12-13, 8 bytes for the word (2915 against 2907) and 8 for the number (3148 against 3140).
  ROW_BYTES = 8

  def test_a_worked_out_row_adds_a_store_and_no_routine
    # `var`: plain numbers here are constants, and the writes that keep them add bytes this
    # test counts.
    column = bytes_of { left = var(:left, 4); draw_text "HELLO WORLD", left, 40, :white }
    both = bytes_of { left = var(:left, 4); top = var(:top, 4); draw_text "HELLO WORLD", left, top, :white }
    number = bytes_of { left = var(:left, 4); count = var(:count, 4); draw_number count, left, 10, :white, digits: 4 }
    number_both = bytes_of do
      # `var`: plain numbers here are constants, and the writes that keep them add bytes this
      # test counts.
      left = var(:left, 4)
      top = var(:top, 4)
      count = var(:count, 4)
      draw_number count, left, top, :white, digits: 4
    end

    assert_operator both - column, :<=, ROW_BYTES
    assert_operator number_both - number, :<=, ROW_BYTES
  end
end
