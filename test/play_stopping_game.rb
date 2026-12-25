# frozen_string_literal: true

require "vblank"

# A game that stops with an error as it plays, for the tests of what a failed play says of it
# (VBlank::Testing::Play): each frame right is held moves along a row of three marks, and the third
# such frame reads past its end. Told `drift`, it also moves along every fourth frame by itself.
module PlayStoppingGame
  GAME = VBlank.game("PLAYSTOPS", consoles: %i[gba]) do
    drift = setting :drift, false
    marks = [8, 16, 24]
    at = 0
    ticks = 0
    game_loop do
      ticks += 1
      at += 1 if held(:right)
      at += 1 if drift && ticks % 4 == 0
      clear_screen :black
      fill_rect marks[at], 40, 8, 8, :green
    end
  end
end
