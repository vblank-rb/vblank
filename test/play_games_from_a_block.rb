# frozen_string_literal: true

require "vblank"

# A file whose one `VBlank.game` line declares two games, for the tests of the command a failed play
# prints: `vblank run` plays the last of them, so a command for the first would play another game.
module PlayGamesFromABlock
  EASY, HARD = Array.new(2) do
    VBlank.game("PLAYTWICE", consoles: %i[gba]) do
      ticks = 0
      game_loop { ticks += 1 }
    end
  end
end
