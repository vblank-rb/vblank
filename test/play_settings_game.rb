# frozen_string_literal: true

require "vblank"

# A game told settings, for the tests of the command a failed play prints: `level` has no default,
# so a command line gives it as text, and the two others are read as the kind their defaults are.
module PlaySettingsGame
  GAME = VBlank.game("PLAYSET", consoles: %i[gba]) do
    level = setting(:level)
    floors = setting :floors, 60
    word = setting :word, "plain"
    given = floors + level.to_s.length + word.length
    ticks = 0
    game_loop { ticks += given }
  end
end
