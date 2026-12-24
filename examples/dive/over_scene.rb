# frozen_string_literal: true

module Dive
  # The screen the dive ends on: its own words, on screen only while this scene is, and
  # nothing else at all — the dive's four layers belong to the dive.
  class OverScene < VBlank::Scene
    def initialize(flow) = @flow = flow

    def update
      layer :over do
        draw_text "OUT OF AIR", :center, 64, :white
        draw_text "PRESS START", :center, 88, :white
      end
      if pressed(:start)
        @flow.fresh = true
        @flow.state = PLAY
      end
    end
  end
end
