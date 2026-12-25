# frozen_string_literal: true

require "vblank"

# A game that names a slice, for the tests of the command a failed play of a smaller build prints.
module PlaySlicedGame
  GAME = VBlank.game("PLAYSLICE", consoles: %i[gba], features: { lamp: [] },
                                  slices: { late: { starts: { x: 100 } } }) do
    x = 0
    ticks = 0
    game_loop do
      x += 1 if held(:right)
      ticks += 1 if feature?(:lamp)
    end
  end
end
