# frozen_string_literal: true

require "test_helper"

# A true or false option given a test the game works out (`both_sides: n > 3`), for the verbs
# only some consoles draw: the line is built once for each, as the two written out are.
class TestOptionsPickedOnTheAdvance < Minitest::Test
  # A square seen from behind, so it shows only where both sides are drawn.
  private def place_from_behind(picked)
    proc do
      screen :bitmap, tear_free: true
      image :wall, width: 8, height: 8, data: (0...64).map { |i| i < 32 ? :red : :blue }
      place :back do
        corners = [point(1, 1, 2), point(-1, 1, 2), point(-1, -1, 2), point(1, -1, 2)]
        face(*corners, picture: :wall, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]])
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      n = 0
      game_loop do
        n += 1
        clear_screen :black
        if picked
          draw_place :back, seen_by: eye, both_sides: n > 3
        elsif n > 3
          draw_place :back, seen_by: eye, both_sides: true
        else
          draw_place :back, seen_by: eye, both_sides: false
        end
      end
    end
  end

  def test_both_sides_of_a_place
    [2, 6].each do |passes|
      written, picked = [false, true].map do |how|
        game_player.run(VBlank.game("SIDES", consoles: [game_console], &place_from_behind(how)).program(console: game_console),
                        frames: passes).screen.shown
      end

      assert_equal written, picked, "after #{passes} passes"
    end
  end
end
