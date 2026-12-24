# frozen_string_literal: true

require "test_helper"

# The first games a DOS program plays, in DOSBox, held to the interpreter pass for pass (DOS::CheckedRun):
# every variable and every pixel of every pass must agree, or the run stops at the first pass that does not.
# Games that only use what every console does are in test/all, where this run plays them too; these are the
# first ones the lowering makes, and the edges of IR::Int32 the processor does differently.
class TestDOSCheckedRun < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  def test_a_game_that_clears_the_screen_plots_pixels_and_counts
    checked(frames: 12) do
      screen :bitmap
      clear_screen :blue
      count = var :count, 0
      steps = var :steps, 0
      game_loop do
        pixel 10, 10, :white
        pixel 319, 199, :red
        pixel 0, 0, :green
        count += 3
        steps = (steps + 7) % 200
      end
    end
  end

  def test_the_screen_ends_the_colour_it_was_cleared_to_and_has_the_pixel_on_it
    played = checked(frames: 3) do
      screen :bitmap
      clear_screen :green
      pixel 5, 6, :white
      halt
    end

    assert_equal VBlank::Graphics::Color.resolve(:white), played.screen.pixel(5, 6)
    assert_equal VBlank::Graphics::Color.resolve(:green), played.screen.pixel(0, 0)
  end

  # Wrapping, division by -1, shifts of 32 or more and a negative count: the numbers the
  # processor does not give the way IR::Int32 does without help.
  EDGES = [0, 1, -1, 7, -7, 31, 32, 33, 255, 65_535, 2_147_483_647, -2_147_483_648, 123_456_789, -98_765].freeze

  def test_every_operator_agrees_with_the_interpreter_on_the_numbers_that_break_a_processor
    EDGES.each_slice(4) do |lefts|
      checked(frames: 4) do
        plus = var :plus, 0
        minus = var :minus, 0
        times = var :times, 0
        divided = var :divided, 0
        modded = var :modded, 0
        shifted_left = var :shifted_left, 0
        shifted_right = var :shifted_right, 0
        anded = var :anded, 0
        ored = var :ored, 0
        xored = var :xored, 0
        less = var :less, 0
        same = var :same, 0
        both = var :both, 0
        either = var :either, 0
        left = var :left, 0
        right = var :right, 0
        game_loop do
          lefts.each do |a|
            EDGES.each do |b|
              left = a
              right = b
              plus = left + right
              minus = left - right
              times = left * right
              divided = left / right if right != 0 # a game that divides by nought stops, as Ruby raises
              modded = left % right if right != 0
              shifted_left = left << right
              shifted_right = left >> right
              anded = left & right
              ored = left | right
              xored = left ^ right
              less = (left < right) ? 1 : 0
              same = (left == right) ? 1 : 0
              both = ((left > 0) & (right > 0)) ? 1 : 0
              either = ((left > 0) | (right > 0)) ? 1 : 0
            end
          end
        end
      end
    end
  end

  def test_rectangles_agree_with_the_interpreter_inside_and_off_the_screen
    checked(frames: 3) do
      screen :bitmap
      clear_screen :black
      fill_rect 10, 10, 20, 30, :red
      fill_rect 100, 50, 7, 3, :green
      x = var :x, 0
      y = var :y, 0
      w = var :w, 0
      h = var :h, 0
      game_loop do
        x = -5
        y = 190
        w = 30
        h = 40
        draw_rect_at x, y, w, h, :blue
        draw_rect_at 310, -3, 50, 8, :white
        draw_rect_at 0, 0, 0, 5, :yellow
        draw_rect_at 4, 4, 5, -2, :yellow
        draw_rect_at 2_147_483_000, 5, 2_000, 4, :white
        draw_rect_at(-2_147_483_000, 5, 2_000, 4, :white)
        draw_rect_at x + 50, y - 150, w * 2, h / 4, :red
      end
    end
  end

  # A picture with a hole in it (the dots are transparent), drawn whole, half off each edge, and where a
  # number the game works out says.
  def test_a_picture_is_drawn_whole_and_half_off_the_screen_as_the_interpreter_draws_it
    checked(frames: 4) do
      screen :bitmap
      clear_screen :blue
      image(:ship, "." => :transparent, "#" => :white, "o" => :red, "x" => :green) do
        <<~ART
          ..##..
          .#oo#.
          ##oo##
          #xxxx#
          .#..#.
        ART
      end
      blit :ship, 20, 30
      here = var :here, 0
      game_loop do
        here += 37
        blit :ship, here % 340 - 3, here % 215 - 2
        blit :ship, 317, 197
        blit :ship, 0, 0
      end
    end
  end

  def test_text_is_drawn_as_the_interpreter_draws_it
    checked(frames: 4) do
      screen :bitmap
      clear_screen :blue
      draw_text "HELLO, DOS 386!", 8, 8, :white
      draw_text "same colour, same picture", 8, 40, :white
      draw_text "SCORE 0123456789", 8, 60, :yellow
      draw_text "EDGE: this line runs off the right side of the screen", 100, 190, :green
      count = var :count, 0
      game_loop do
        count += 1
        draw_text "FRAME", 200, 100, :red
        draw_text "", 5, 5, :red
      end
    end
  end

  def test_numbers_drawn_as_the_game_runs_agree_with_the_interpreter
    checked(frames: 6) do
      screen :bitmap
      clear_screen :black
      score = var :score, 0
      draw_number 1234, 8, 8, :white
      game_loop do
        score += 137
        draw_number score, 8, 30, :green, digits: 6
        draw_number score % 1000, 8, 50, :yellow, digits: 5, leading_zeros: true
        draw_number 0 - score, 100, 70, :red, digits: 4
      end
    end
  end

  # A text whose colour is picked as the game runs, kept as a picture in each colour: the number that picks
  # turns on and off, and the picture shows the colour picked on each pass.
  def test_a_text_in_a_colour_picked_as_the_game_runs_shows_the_colour_picked
    run = checked(frames: 5) do
      screen :bitmap
      lit = var :lit, 0
      game_loop do
        clear_screen :black
        lit = 1 - lit
        draw_text "BLINK", 8, 8, %i[white red], showing: lit
      end
    end

    refute_equal VBlank::Graphics::Color.resolve(:black), run.screen.pixel(8, 8)
  end

  # Passes heavy enough that some end just before a retrace, which the reader would look at only after the
  # program was through its wait and into the next pass: each pass is held for the reader, so every one is read
  # (Runtime::Frame::READER_HOLDS). Two big sprites turned and doubled every pass did that on the 320 x 240 screen.
  def test_every_pass_is_read_however_close_to_a_retrace_it_ends
    checked(frames: 30) do
      screen :bitmap
      colors :base, %i[transparent red green blue]
      image :big, width: 64, height: 64, places: Array.new(4096) { |i| i % 4 }, colors: :base
      clear_screen :cyan
      sprites = Array.new(2) { |i| sprite :big, at: [40 + (i * 30), 60 + (i * 10)], over_picture: true }
      game_loop do
        sprites.each do |each|
          each.scale 2.0
          each.turn 3
        end
      end
    end
  end

  def test_repeat_and_if_and_else_agree
    checked(frames: 5) do
      total = var :total, 0
      game_loop do
        repeat(5) { |i| total += i * 3 }
        if total > 40
          total -= 25
        else
          total += 1
        end
      end
    end
  end

  def test_a_game_that_halts_ends_the_run
    played = checked(frames: 20) do
      count = var :count, 0
      game_loop do
        count += 1
        halt if count == 4
      end
    end

    assert_equal 4, played[:count]
  end

  # The third pass and the fourth, which halts, each take two frames. No pass comes after the
  # third's wait to read how many frames it took, so the run reads them as it ends, and the
  # interpreter's fourth pass counts two.
  def test_a_game_that_halts_on_a_pass_of_two_frames_counts_the_frames_of_the_slow_passes
    program = program_of do
      screen :bitmap
      count = var :count, 0
      work = var :work, 0
      ticks = var :ticks, 0
      once_a_frame { ticks += 1 }
      game_loop do
        count += 1
        repeat(30_000) { work += 1 } if count >= 3
        halt if count == 4
      end
    end
    run = DOS::CheckedRun.new
    played = run.run(program, frames: 20)

    assert_equal 4, played[:count]
    assert_operator run.frames_took(4), :>, 1, "the third pass was meant to take more than a frame"
  end

  # A variant whose screen is not made yet is refused, not built for 320 × 200 while it is told
  # another size.
  def test_a_game_with_a_screen_variant_is_refused_naming_the_variant
    %i[vesa_640x480].each do |variant|
      game = VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: variant }) do
        screen :bitmap
        halt
      end
      error = assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(game.program(console: :dos)) }

      assert_match(/cannot make that screen yet/, error.message)
      assert_match(VBlank::Console.for(:dos).variant(variant).title, error.message)
    end
  end

  def test_a_step_the_build_does_not_make_yet_is_refused_by_name
    error = assert_raises(DOS::Lowering::NotMadeYet) do
      checked(frames: 2) do
        screen :tiled
        image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
        tiles :ground, "#" => :stripe
        background :field, tiles: :ground, map: ["#" * 32] * 20
        game_loop { spotlight at: [120, 80], radius: 40, dark: 75 }
      end
    end

    assert_match(/does not make that yet/, error.message)
  end

  # A game that divides by a number that has come to nought stops where the interpreter stops it,
  # with the same words (the runtime's rt_div32 and rt_mod32 each have a branch for it).
  def test_dividing_by_nought_stops_the_game_as_the_interpreter_does
    error = assert_raises(VBlank::IR::ProgramError) do
      checked(frames: 8) do
        screen :bitmap
        left = var :left, 3
        result = var :result, 0
        game_loop do
          left -= 1
          result = 12 / left
        end
      end
    end

    assert_match(/divided by 0/, error.message)
  end

  def test_the_remainder_by_nought_stops_the_game_as_the_interpreter_does
    error = assert_raises(VBlank::IR::ProgramError) do
      checked(frames: 8) do
        screen :bitmap
        left = var :left, 3
        result = var :result, 0
        game_loop do
          left -= 1
          result = 12 % left
        end
      end
    end

    assert_match(/divided by 0/, error.message)
  end

  private

  def program_of(&game)
    VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)
  end

  def checked(frames:, &game) = DOS::CheckedRun.new.run(program_of(&game), frames: frames)
end
