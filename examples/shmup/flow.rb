# frozen_string_literal: true

# The two screens of the shmup are each a scene class: what a scene declares goes in its
# `initialize`, and what it does each frame goes in `update`. What a part declares while its scene's
# `initialize` runs belongs to that scene, so the ship, enemies, boss and HUD are on screen while
# you play and gone on the game-over screen, with nothing to hide by hand. The scenes tell the
# game's loop which one is next through a Flow, which they and the loop share.
module Shmup
  # Which screen the game is on.
  class Flow
    attr_accessor :state

    def initialize = @state = PLAYING
  end
end
