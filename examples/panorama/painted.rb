# frozen_string_literal: true

module Panorama
  # The two scenes painted pixel by pixel on a bitmap screen: the Advance, the PlayStation, DOS and
  # every computer's build.
  module Painted
    # The game's screen, the size it would like. Where the build cannot give it, it gives its own.
    def self.declare_screen(game) = game.screen(:bitmap, size: [WIDTH, HEIGHT])

    # The picture's colours, row by row.
    def self.pixels = Array.new(WIDTH * HEIGHT) { |at| Panorama.color_at(at % WIDTH, at / WIDTH) }

    # THE TITLE, on the game's screen: the picture whole where it fits, panned where it does not.
    class Title < VBlank::Scene
      def initialize(pan)
        @pan = pan
        screen :bitmap
        image :view, width: WIDTH, height: HEIGHT, data: Painted.pixels
      end

      def update
        if screen_width >= WIDTH && screen_height >= HEIGHT
          # It fits: draw it in the middle of whatever screen this is.
          blit :view, (screen_width - WIDTH) / 2, (screen_height - HEIGHT) / 2
        else
          # It does not: show the middle rows, and walk the screen from the picture's left edge to
          # its right and back. Drawing at a place left of the screen's edge shows the part of the
          # picture to the right of it; what falls off the screen is not drawn.
          blit :view, -@pan.at, (screen_height - HEIGHT) / 2
          @pan.move(WIDTH - screen_width)
        end
      end
    end

    # THE WALK, on a 240×160 screen of its own, as a game laid out for the Advance plays. A computer
    # shows it at that size in the middle of the window.
    class Walk < VBlank::Scene
      def initialize
        screen :bitmap, size: WALK
        @x = WALK[0] / 2
        @y = WALK[1] / 2
      end

      def update
        clear_screen :gray
        @x += 2 if held(:right)
        @x -= 2 if held(:left)
        @y += 2 if held(:down)
        @y -= 2 if held(:up)
        @x = @x.clamp(0, screen_width - BOX)
        @y = @y.clamp(0, screen_height - BOX)
        draw_rect_at @x, @y, BOX, BOX, :white
      end
    end
  end
end
