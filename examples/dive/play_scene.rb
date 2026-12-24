# frozen_string_literal: true

module Dive
  # The dive itself: the sea, the diver, the fish and the gauge, made once here, in this order.
  class PlayScene < VBlank::Scene
    def initialize(flow)
      @flow = flow
      @blacking_out = false # Whether the world is going dark
      @down = 0  # Where you are, below nought in the sea and above it in the air
      @depth = 0 # How much sea is above you, which the scenery follows
      @sank = 0  # How much of it went past you this frame
      @sea = Sea.new(self)
      @diver = Diver.new(self)
      @fish = Fish.new(self)
      @gauge = Gauge.new(self)
    end

    def update
      # Back to the surface with a full tank, asked for by the title or by the screen the
      # last dive ended on. Neither of those knows what has to be put back, which is the
      # point of asking here.
      if @flow.fresh
        @down = -RISE
        @diver.reset
        @gauge.reset
        @flow.fresh = false
      end

      @down += SINK if held(:down)
      @down -= SINK if held(:up)
      @down = @down.clamp(-RISE, DEEPEST)

      # One number, read two ways. The sea scrolls by however much of it is above you,
      # which stops at nought; the diver climbs by however far past the top you have gone,
      # which is nought until you get there. So the two never fight over the same pixel.
      #
      # And how far that moved this frame, which is what the fish undo to stay where they
      # were in the water while you go past them.
      @sank = @down.clamp(0, DEEPEST) - @depth
      @depth = @down.clamp(0, DEEPEST)
      @sea.follow(@depth)
      @diver.update(@down.clamp(-RISE, 0), @sea.surface_on_screen(@depth))
      @fish.update(@sank, @sea.surface_on_screen(@depth))

      @gauge.spend 1
      @gauge.spend 1 if @down > HARD_WORK
      @gauge.refill BREATH if @down < 0 # breathing, with your head out
      @gauge.update

      # Out of air. The world goes dark, and the scene waits for it to actually arrive
      # before handing over — fading out leaves the screen black on purpose, so whatever
      # is drawn next is invisible until something lifts it. Reading `fade_level` is what
      # waits: 0 is the picture as drawn and 100 is nothing but the colour.
      #
      # This fade names no layer, and that is deliberate rather than a simplification.
      # Placing a fade at a depth is the one thing only the display's blend unit can do,
      # and seeing through a layer is the other — it does one at a time. A plain fade
      # moves the colours instead, which reaches everything that draws from them, so the
      # water goes on showing the diver all the way down into the dark. Ask for a placed
      # one here and the water turns solid until the fade lifts, and the build says so.
      if @gauge.empty? && !@blacking_out
        fade_out :black, duration: BLACKOUT_SECONDS
        @blacking_out = true
      end
      if @blacking_out
        if fade_level == 100
          @flow.state = OVER
          fade_in duration: BLACKOUT_SECONDS
          @blacking_out = false
        end
      end
    end
  end
end
