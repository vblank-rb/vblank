# frozen_string_literal: true

require "vblank"

# The second game of play_game_with_second.rb.
module PlayGameDeclaredSecond
  GAME = VBlank.game("PLAYAFTER", consoles: %i[gba]) do
    ticks = 0
    game_loop { ticks += 2 }
  end
end
