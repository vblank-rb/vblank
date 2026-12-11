# frozen_string_literal: true

require "test_helper"

# `pixel` checks a place written in the game against the screen while the game is built, and
# draws a place the game works out as it plays, whatever that place is then.
class TestPixelOfPlayedCoordinates < Minitest::Test
  private def picture(frames, &game)
    program = VBlank.game("PIXELAT", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    game_player.run(program, frames: frames).screen
  end

  def test_a_pixel_at_a_place_the_game_works_out_is_drawn
    shown = picture(3) do
      screen :bitmap
      game_loop do
        300.times { |n| pixel n * 3 % 150, n % 140, :red }
      end
    end

    red = VBlank::Graphics::Color.resolve(:red)
    assert_equal red, shown.pixel(3, 1), "n = 1"
    assert_equal red, shown.pixel(147, 19), "n = 299"
  end

  def test_a_pixel_at_a_place_off_the_screen_is_refused
    past_the_right_edge = VBlank::Console.described(game_console).screen_width
    error = assert_raises(ArgumentError) do
      picture(1) do
        screen :bitmap
        game_loop { pixel past_the_right_edge, 10, :red }
      end
    end

    assert_match(/outside the screen/, error.message)
  end
end
