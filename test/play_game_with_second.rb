# frozen_string_literal: true

require "vblank"

# A file that ends by requiring a file that declares a game of its own, which `vblank run` would
# then play, for the tests of the command a failed play prints.
module PlayGameWithSecond
  GAME = VBlank.game("PLAYBEFORE", consoles: %i[gba]) do
    ticks = 0
    game_loop { ticks += 1 }
  end
end

require_relative "play_game_declared_second"
