# frozen_string_literal: true

require "test_helper"

# What only a screen the game paints itself needs a declaration for: a picture turned by `mirror`,
# and the letters a canvas draws. Each is declared by the line that first needs it, and must still
# be there when the build takes back its walk of that line and walks it again.
class TestDeclarationsKeptThroughAnUndoneWalkOnTheAdvance < Minitest::Test
  private def played(game)
    player = game_player
    player.run(game.program(console: game_console), frames: 10)
    player
  end

  def test_a_picture_turned_in_a_loop_walked_again
    game = VBlank.game("TURNED", consoles: [game_console]) do
      screen :bitmap
      image(:half, "#" => :red, "." => :black) { "####....\n" * 8 }
      game_loop do
        3.times do
          blit mirror(:half), 20, 20
          break if held(:a)
        end
      end
    end

    assert_equal VBlank::Graphics::Color.resolve(:red), played(game).screen.pixel(25, 20)
  end

  def test_canvas_letters_drawn_in_a_loop_walked_again
    game = VBlank.game("LETTERS", consoles: [game_console]) do
      screen :tiled
      pad = canvas :pad, width: 64, height: 16, colors: %i[transparent white]
      background :panel, tiles: :pad, map: pad.cells
      game_loop do
        3.times do
          pad.draw_text "I", 0, 0, :white
          break if held(:a)
        end
      end
    end
    player = played(game)
    lit = (0...8).any? { |x| (0...8).any? { |y| player.screen.pixel(x, y) == VBlank::Graphics::Color.resolve(:white) } }

    assert lit, "no letter was drawn"
  end
end
