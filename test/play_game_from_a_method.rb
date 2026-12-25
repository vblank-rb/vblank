# frozen_string_literal: true

require "vblank"

# A file that declares its game only when a method is called, for the tests of the command a failed
# play prints: `vblank run` loads the file and finds no game.
module PlayGameFromAMethod
  def self.game(step)
    VBlank.game("PLAYMADE", consoles: %i[gba]) do
      ticks = 0
      game_loop { ticks += step }
    end
  end
end
