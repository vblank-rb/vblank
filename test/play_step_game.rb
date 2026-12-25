# frozen_string_literal: true

require "vblank"

# A game for the tests of playing step by step (VBlank::Testing::Play): a title that waits for
# start, then a square for each of two players, and a count of the presses of A.
module PlayStepGame
  TITLE = 0
  PLAYING = 1

  GAME = VBlank.game("PLAYSTEP", consoles: %i[gba]) do
    screen = TITLE
    x = 40
    rival_x = 40
    picks = 0
    game_loop do
      if screen == TITLE
        screen = PLAYING if pressed(:start)
      else
        x += 2 if held(:right)
        rival_x += 2 if held(:right, player: 2)
        picks += 1 if pressed(:a)
      end
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
      fill_rect rival_x, 80, 8, 8, :red
    end
  end
end
