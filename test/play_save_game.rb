# frozen_string_literal: true

require "vblank"

# A game for the tests of saves in a play (Testing::Play), alone in its file so that the line a
# failure prints can run it. It keeps a best score in a `save_var`, and a board with its lives in
# one of two save slots when START is pressed. UP adds 10 to the best score, DOWN takes a life, A
# adds 1 to the square under the cursor, RIGHT moves the cursor, SELECT changes the slot, and B
# loads the slot. SAVED on the screen says that the save is in save memory.
module PlaySaveGame
  GAME = VBlank.game("PLAYSAVE", consoles: %i[gba]) do
    best = save_var :best, 0
    board = [0, 0, 0, 0]
    cursor = 0
    lives = 5
    slot = 0
    asked = false
    files = save_data :file, copies: 2 do
      keep board, cursor, lives
    end

    game_loop do
      cursor = (cursor + 1) % 4 if pressed(:right)
      board[cursor] += 1 if pressed(:a)
      best += 10 if pressed(:up)
      lives -= 1 if pressed(:down)
      slot = 1 - slot if pressed(:select)
      if pressed(:start)
        files[slot].save
        asked = true
      end
      files[slot].load if pressed(:b)

      clear_screen :black
      draw_number lives, 8, 8, :white
      draw_number best, 8, 24, :white
      draw_number board[0], 8, 40, :white
      draw_text "SAVED", 40, 8, :white if asked && !files.saving?
    end
  end
end
