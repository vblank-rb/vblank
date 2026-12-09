# frozen_string_literal: true

require "test_helper"

# A painted game and a tiled one in which each pass moves a box, for the console named.
module MovingPictureGames
  # Each pass moves the box, so only the right pairing of the console's frames with the
  # interpreter's agrees, on a painted screen and on a tiled one — and it is at the frame asked
  # for.
  private def assert_lines_up_at_the_frame_asked_for(console)
    asked = [2, 5]
    [boxes(console), walker(console)].each do |program|
      asked.each do |frame|
        oracle, picture, ran = backend_pictures(program, frames: frame)

        assert_equal frame, ran, program.walk.find { |node| node.kind == :screen }.mode
        assert_empty mismatched_pixels(oracle, picture)
      end
    end
  end

  # The picture is lined up on the pass before the last the cartridge counted (LineUp#shows_pass_before_last), and
  # is only worth that if a cartridge a pass behind or a pass ahead cannot pass: the interpreter's picture one pass
  # either side of the one chosen must differ from the cartridge's.
  private def assert_a_pass_either_side_differs(console)
    [boxes(console), walker(console)].each do |program|
      [2, 5].each do |frame|
        _, picture, ran = backend_pictures(program, frames: frame)

        [ran - 1, ran + 1].each do |other|
          shown = VBlank::IR::Backends::Reference.new.run(program, frames: other).screen.shown
          refute_empty mismatched_pixels(shown, picture),
                       "#{program.walk.find { |node| node.kind == :screen }.mode}: the interpreter's picture at pass #{other} " \
                       "(the line-up chose #{ran}) matches the cartridge's at frame #{frame}"
        end
      end
    end
  end

  private def boxes(console)
    VBlank.game("BOXES", consoles: [console]) do
      screen :bitmap
      x = var :x, 8
      game_loop do
        clear_screen :white
        draw_rect_at x, 8, 8, 8, :red
        draw_rect_at 144, 128, 16, 16, :blue
        x += 4
      end
    end.program
  end

  private def walker(console)
    VBlank.game("WALKER", consoles: [console]) do
      screen :tiled
      image(:box, "#" => :red) { Array.new(8) { "#" * 8 }.join("\n") }
      hero = sprite :box, at: [0, 20]
      game_loop { hero.x += 4 }
    end.program
  end
end

# The picture check playing a Color cartridge beside the interpreter, which it does only on the
# interpreter's run: every other run compares its own lowered game instead. How a difference is
# reported is in test/all/vblank/testing/test_pictures_on_each_console.rb.
class TestPicturesOnEachConsoleInterpreter < Minitest::Test
  include VBlank::Testing::Pictures
  include MovingPictureGames

  COLOR = VBlank::Console::COLOR

  def test_a_color_program_is_compared_as_a_color_cartridge
    program = boxes(:gbc)
    oracle, console, = backend_pictures(program, frames: 4)

    assert_equal COLOR.screen_width * COLOR.screen_height, console.size, "the Color's screen"
    assert_equal Color.resolve(:blue), pixel_at(console, 150, 134), "the Color's bottom right corner"
    assert_empty mismatched_pixels(oracle, console)
  end

  # So a Color picture is compared at the frame asked for, however long its cartridge sets up.
  def test_a_moving_color_picture_lines_up_at_the_frame_asked_for
    assert_lines_up_at_the_frame_asked_for(:gbc)
  end

  # ...and not a pass either side of it: a cartridge a pass behind or ahead differs from the picture chosen.
  def test_a_moving_picture_a_pass_off_either_way_differs
    assert_a_pass_either_side_differs(:gbc)
  end
end
