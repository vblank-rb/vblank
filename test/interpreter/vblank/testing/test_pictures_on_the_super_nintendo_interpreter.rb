# frozen_string_literal: true

require "test_helper"
require "interpreter/vblank/testing/test_pictures_on_each_console_interpreter"
require "slow_pass_games"

# The picture check playing a Super Nintendo cartridge beside the interpreter, which it does only on
# the interpreter's run: every other run compares its own lowered game instead.
class TestPicturesOnTheSuperNintendoInterpreter < Minitest::Test
  include VBlank::Testing::Pictures
  include MovingPictureGames

  SUPER_NINTENDO = VBlank::Console::SUPER_NINTENDO

  def test_a_super_nintendo_program_is_compared_as_its_cartridge
    oracle, console, = backend_pictures(boxes(:snes), frames: 4)

    assert_equal SUPER_NINTENDO.screen_width * SUPER_NINTENDO.screen_height, console.size, "its screen"
    assert_equal Color.resolve(:blue), pixel_at(console, 150, 134), "its blue box"
    assert_empty mismatched_pixels(oracle, console)
  end

  # So a Super Nintendo picture is compared at the frame asked for, however long its cartridge
  # sets up.
  def test_a_moving_picture_lines_up_at_the_frame_asked_for
    assert_lines_up_at_the_frame_asked_for(:snes)
  end

  # ...and not a pass either side of it: a cartridge a pass behind or ahead differs from the picture chosen.
  def test_a_moving_picture_a_pass_off_either_way_differs
    assert_a_pass_either_side_differs(:snes)
  end

  # A cartridge that cannot finish the pass after the one asked for within the wait (MOST_FRAMES_FOR_A_PASS) is
  # not compared at the pass it did reach: that picture agrees with the interpreter's at that pass whatever the
  # speed, so the check says the game is too slow instead.
  def test_a_cartridge_too_slow_to_finish_the_pass_fails
    slow = VBlank.game("SLOW", consoles: [:snes]) do
      screen :bitmap
      x = var :x, 8
      work = var :work, 0
      game_loop do
        clear_screen :white
        draw_rect_at x, 8, 8, 8, :red
        x += 4
        repeat(20_000_000) { work += 1 }
      end
    end.program

    assert_raises(VBlank::Testing::Pictures::OverBudget) { backend_pictures(slow, frames: 2) }
  end

  # The wait is per pass, not for the whole run: a cartridge whose every pass takes two frames, asked for many
  # passes, is slow but keeps up with its game, and is compared at the pass asked for.
  def test_a_cartridge_with_two_frame_passes_is_compared_at_the_pass_asked_for
    turns = SlowPassGames.slow_pass_turns(:snes) # a pass that ends half way into its second frame
    slow = VBlank.game("TWO FRAMES", consoles: [:snes]) do
      screen :bitmap
      x = var :x, 8
      work = var :work, 0
      game_loop do
        clear_screen :white
        draw_rect_at x.clamp(0, 200), 8, 8, 8, :red
        x += 1
        repeat(turns) { work += 3 }
      end
    end.program

    backend_pictures(slow, frames: 400)
  end
end
