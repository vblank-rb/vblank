# frozen_string_literal: true

module Shmup
  # The game-over screen: its own text, shown only while this scene is active. START
  # begins a fresh game: `start_over` puts the playing scene's fields, enemies and sprites
  # back as `initialize` left them, and the playing scene then spawns the opening flock.
  class GameOverScene < VBlank::Scene
    def initialize(flow, play)
      @flow = flow
      @play = play
    end

    def update
      draw_text "GAME OVER",   :center, 68, :red
      draw_text "PRESS START", :center, 88, :white
      if pressed(:start)
        start_over @play # the scene's whole play back as declared
        @play.spawn_opening_flock
        @flow.state = PLAYING
      end
    end
  end
end
