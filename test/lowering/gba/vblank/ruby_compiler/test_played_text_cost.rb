# frozen_string_literal: true

require "test_helper"
require "stringio"

# What text the game works out costs on the Advance, on the plain Ruby compiler: the instructions a frame takes
# (Diagnostics::Profiler), over the same game with the text left out.
#
# The bar is how the console's own games write a number to the screen: one division by ten for each digit (the Advance has no
# divide instruction, so a game calls the BIOS or multiplies by a reciprocal), a character code stored for each, and the
# digits turned round. `draw_number`'s own work is that, and its digit split is the budget for building a text: no more than
# a score and a few words, a few hundred instructions a pass. Drawing is a different bill: see DRAW_GAP below.
class TestPlayedTextCost < Minitest::Test
  # Instructions a frame to build "S #{s}": two letters and a number of up to ten digits, measured on the interpreter's
  # profile of the lowered ARM. Budget, with headroom: no game's score takes longer than this to turn into digits.
  BUILD_BUDGET = 260

  # Instructions a frame to build format("HP %3d/%3d", s, 100): two numbers, two widths, padding by a loop.
  FORMAT_BUDGET = 560

  def test_a_line_of_words_and_a_number_costs_a_few_hundred_instructions_to_build
    base = profiled { s = 5; n = 0; game_loop { s += 1; n = s } }
    built = profiled { s = 5; n = 0; game_loop { s += 1; n = "S #{s}".size } }

    assert_operator built - base, :<=, BUILD_BUDGET
  end

  def test_a_format_of_two_numbers_in_widths_costs_about_twice_a_line
    base = profiled { s = 5; n = 0; game_loop { s += 1; n = s } }
    built = profiled { s = 5; n = 0; game_loop { s += 1; n = format("HP %3d/%3d", s, 100).size } }

    assert_operator built - base, :<=, FORMAT_BUDGET
  end

  # Drawing "S #{s}" (two letters and the digits of s) costs no more than this many instructions a
  # frame, where `draw_number s, 8, 8, :white, digits: 4` costs about four fifths of it. It was five
  # times that when each lit pixel was a rectangle of its own.
  DRAW_INSTRUCTIONS = 1250

  # A letter of a list of character codes (DSL::ListText) is drawn by the same kind of loop
  # `draw_number` draws a digit with: the row of the letter read once, then a store for each lit
  # pixel and nothing for the unlit ones. So the digits of played text cost no more than the
  # digits `draw_number` draws, the letter's width and the next letter's place included.
  SAME_DIGITS_RATIO = 1.0

  def test_drawing_played_text_costs_about_what_drawing_a_number_does
    base = profiled { s = 5; game_loop { s += 1 } }
    text = profiled { s = 5; game_loop { s += 1; draw_text "S #{s}", 8, 8, :white } }

    assert_operator text - base, :<=, DRAW_INSTRUCTIONS
  end

  def test_drawing_the_digits_of_played_text_costs_about_what_draw_number_does
    base = profiled { s = 5; game_loop { s += 1 } }
    text = profiled { s = 5; game_loop { s += 1; draw_text "#{s}", 8, 8, :white } }
    number = profiled { s = 5; game_loop { s += 1; draw_number s, 8, 8, :white, digits: 4 } }

    assert_operator text - base, :<=, SAME_DIGITS_RATIO * (number - base)
  end

  private

  def profiled(&game)
    rom = VBlank.build("COST", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 30, picture: false).samples_per_frame
  end
end
