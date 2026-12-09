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

  # A gap, written here so it cannot grow unseen: `draw_text` of a list of character codes (DSL::ListText) reads each
  # letter's rows out of the font's tables as the game runs and paints each lit pixel as a rectangle, so a letter costs
  # several times what a digit of `draw_number` does. Played text is drawn that way. Drawing "S #{s}" costs this many
  # instructions a frame at most, where `draw_number s, 8, 8, :white, digits: 4` costs about a fifth of it. The way to close
  # it is a faster ListText routine (a letter's rows blitted whole, as a known word is), which every list of codes then gets.
  DRAW_GAP_INSTRUCTIONS = 5600

  def test_drawing_played_text_is_the_known_gap_to_draw_number
    base = profiled { s = 5; game_loop { s += 1 } }
    text = profiled { s = 5; game_loop { s += 1; draw_text "S #{s}", 8, 8, :white } }
    number = profiled { s = 5; game_loop { s += 1; draw_number s, 8, 8, :white, digits: 4 } }

    assert_operator text - base, :<=, DRAW_GAP_INSTRUCTIONS
    assert_operator text - base, :>, 2 * (number - base), "drawing played text is no longer the gap: say so, and tighten the pin"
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
