# frozen_string_literal: true

module Shmup
  # The field: the ship, the enemies, the boss and the score, made once here, in this order.
  class PlayScene < VBlank::Scene
    def initialize(flow, random)
      @flow = flow
      @new_flock = true # Whether the opening flock is asked for, now and after a start over
      @leaving = false  # Whether the field is dimming on the way to the game-over screen
      @enemies = layer(:enemies) { Enemies.new(self, random) }
      @player = layer(:ship) { Player.new(self) }
      @hud = layer(:ui) { Hud.new(self) }
      # The boss goes in the same layer as the enemies, so the ship flies in front of it.
      # It takes the ship and the HUD up front because it shoots at one and scores on the
      # other, and its behaviour is `func`s declared once rather than a per-frame block.
      @boss = layer(:enemies) { Boss.new(self, @player, @hud) }
    end

    # Asks for the opening flock again, which the scene spawns on its next pass.
    def spawn_opening_flock = @new_flock = true

    def update
      # After a start over there are no enemies, so the opening flock is spawned again.
      if @new_flock
        @enemies.spawn_flock
        @new_flock = false
      end

      @player.update
      @enemies.update(@player, @hud)
      @boss.update

      # Out of ships: dim the field away, and hand over only once it is properly dark.
      #
      # Fading out leaves the screen black on purpose, so anything drawn next is invisible
      # until something lifts it — which means the switch has to wait for the fade. That's
      # what reading `fade_level` is for: 0 is the picture as drawn, 100 is nothing but the
      # color, so `== 100` is "it has arrived". Then swap screens while nobody can see it
      # and bring the new one up. The player sees one smooth dip to black and back.
      #
      # `under: :ui` puts the fade below the score, so the field and the ships in it go
      # dark and the numbers stay readable all the way down — the arcade thing where the
      # game disappears and the score you just got does not.
      if @hud.lives <= 0 && !@leaving
        fade_out :black, duration: 0.2, under: :ui
        @leaving = true
      end
      if @leaving
        if fade_level == 100
          @flow.state = GAME_OVER
          fade_in duration: 0.2
          @leaving = false
        end
      end
    end
  end
end
