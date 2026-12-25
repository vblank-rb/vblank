# frozen_string_literal: true

require "vblank"
require "play_two_games" # found by the load path, which `rake test` adds to and `vblank run` does not

# A game in a file that needs the load path the tests run with, for the tests of the command a
# failed play prints.
module PlayNeedsLoadPath
  GAME = VBlank.game("PLAYNEEDS", consoles: %i[gba]) do
    ticks = 0
    game_loop { ticks += 1 }
  end
end
