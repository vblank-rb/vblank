# frozen_string_literal: true

require "vblank"

# A file that declares two games, for the tests of the command a failed play prints: `vblank run`
# plays the last game a file declares, so it cannot be told to play the first.
module PlayTwoGames
  FIRST = VBlank.game("PLAYFIRST", consoles: %i[gba]) do
    ticks = 0
    game_loop { ticks += 1 }
  end

  SECOND = VBlank.game("PLAYSECOND", consoles: %i[gba]) do
    ticks = 0
    game_loop { ticks += 2 }
  end
end
