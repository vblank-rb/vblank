# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A written-out Array of numbers the game works out, handed to a verb: a face held to a window of the screen. Here
# because only two consoles draw places, and what the compiler hands the verb is one answer.
class TestNumbersHanded < Minitest::Test
  include RubyAnswers

  WALL = "########\n" * 8
  RED = VBlank::Graphics::Color.resolve(:red)

  def test_each_number_is_as_it_was_when_the_array_was_made
    player = played_game(3, :compiled, &faces_game)

    assert_equal [100, 139, 40, 119], edges_of_red(player.screen)
  end

  def test_an_array_of_other_than_numbers_is_refused
    refused("a flag", /An Array of other than numbers, worked out by the game and handed to `camera`/, on: :compiled) do
      m = 0
      game_loop do
        m += 1
        camera [m > 1, 2], 0
      end
    end
  end

  private def faces_game
    proc do
      screen :bitmap, tear_free: true
      image(:wall, "#" => :red) { WALL }
      place :room do
        a = point(-4.0, 4.0, 2.0)
        b = point(4.0, 4.0, 2.0)
        c = point(4.0, -4.0, 2.0)
        d = point(-4.0, -4.0, 2.0)
        face a, b, c, d, picture: :wall, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      left = 99
      game_loop do
        clear_screen :black
        left = 100
        window = [left, left - 60, left + 40, left + 20]
        left = 0
        draw_place :room, seen_by: eye, window: window
      end
    end
  end

  private def edges_of_red(screen)
    red = (0...160).flat_map { |y| (0...240).filter_map { |x| [x, y] if screen.pixel(x, y) == RED } }
    [*red.map(&:first).minmax, *red.map(&:last).minmax]
  end
end
