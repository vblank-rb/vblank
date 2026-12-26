# frozen_string_literal: true

require "vblank"

# A game for the tests of approved pictures in a play (Testing::Play's `assert_looks_like`): a
# square that RIGHT moves on, and one white pixel that A puts on the screen.
module PlayPictureGame
  GAME = VBlank.game("PLAYPICTURE", consoles: %i[gba]) do
    x = 40
    dot = false
    game_loop do
      x += 8 if pressed(:right)
      dot = true if pressed(:a)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
      fill_rect 100, 90, 1, 1, :white if dot
    end
  end
end
