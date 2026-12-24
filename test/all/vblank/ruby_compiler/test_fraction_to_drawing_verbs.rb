# frozen_string_literal: true

require "test_helper"

# A verb that draws, or counts, takes a fraction the game works out as the whole number at or below
# it: a fraction is drawn in the pixel it is in.
class TestFractionToDrawingVerbs < Minitest::Test
  def test_drawing_verbs_draw_a_fraction_in_its_pixel
    drawn = screen_of(still_game(5))
    assert_operator drawn.flatten.uniq.size, :>, 3, "the game draws nothing to compare"
    assert_equal drawn, screen_of(still_game(5.75))
  end

  private def screen_of(game)
    player = game_player.run(game.program(console: game_console), frames: 8)
    (0...40).map { |y| (0...60).map { |x| player.screen.pixel(x, y) } }
  end

  private def still_game(place)
    VBlank.game("AT A FRACTION", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      x = place
      score = 7
      game_loop do
        x += 0
        pixel x, 30, :white
        pixel 30, x, :white
        fill_rect x, 10, x, 4, :red
        draw_rect_at 20, x, 4, x, :green
        blit :dot, 40, x
        draw_text "A", x, 22, :white
        draw_number score, x, 32, :white
        repeat(x) { |i| pixel i * 2, 38, :blue }
        pixel 1, 1, :white if box(x, 2, 4, 4).overlaps?(box(9, 2, 4, 4))
      end
    end
  end
end
