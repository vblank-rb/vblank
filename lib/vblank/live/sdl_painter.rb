# frozen_string_literal: true

module VBlank
  module Live
    # A Menu's or a RecordingsScreen's boxes and words drawn with one SDL renderer, which has its
    # own picture of the menu's letters (an SDL texture).
    class SDLPainter
      CORNER_STEPS = 8 # Straight pieces a round corner is drawn with

      # +sdl+ is Live::SDL's binding, +renderer+ the renderer to draw with.
      def initialize(sdl, renderer)
        @sdl = sdl
        @renderer = renderer
        @letters = @letters_density = nil
      end

      # Draws +drawing+ (WindowMenu::Box and Words, back to front), made for a screen of +density+.
      def paint(drawing, density)
        upload_letters(density)
        drawing.each { |part| part.is_a?(WindowMenu::Box) ? draw_box(part) : draw_words(part) }
      end

      # The menu font's picture of every letter at +density+, on the screen's card, from which each
      # letter of the words is copied: white, as opaque as the letter covers each pixel, and
      # coloured as it is copied. A window moved to a screen of another density has it put there
      # again.
      def upload_letters(density)
        atlas = Graphics::MenuFont.load.atlas(density)
        return if @letters_density == atlas.density

        destroy
        @letters = @sdl.SDL_CreateTexture(@renderer, SDL::PIXELFORMAT_ABGR8888, SDL::TEXTUREACCESS_STATIC, atlas.width,
                                          atlas.height)
        raise SDL::Failed, "SDL cannot make the menu's letters: #{@sdl.SDL_GetError}." if @letters.null?

        pixels = atlas.alpha.unpack("C*").flat_map { |covered| [255, 255, 255, covered] }.pack("C*")
        @sdl.SDL_UpdateTexture(@letters, nil, pixels, atlas.width * 4)
        @sdl.SDL_SetTextureBlendMode(@letters, SDL::BLENDMODE_BLEND)
        @sdl.SDL_SetTextureScaleMode(@letters, SDL::SCALEMODE_LINEAR)
        @letters_density = atlas.density
      end

      # Frees the letters. Must happen before the renderer goes.
      def destroy
        @sdl.SDL_DestroyTexture(@letters) if @letters && !@letters.null?
        @letters = @letters_density = nil
      end

      private

      # Each letter of +words+ copied from the letters' picture to its place, in its colour.
      def draw_words(words)
        red, green, blue, opacity = words.color
        @sdl.SDL_SetTextureColorMod(@letters, red, green, blue)
        @sdl.SDL_SetTextureAlphaMod(@letters, opacity)
        words.letters.each do |letter|
          @sdl.SDL_RenderTexture(@renderer, @letters, letter.from.pack("e4"), letter.to.pack("e4"))
        end
      end

      # A box with round corners as triangles: a fan from its middle out to its edge, and round the
      # edge a band a pixel wide that fades from its colour to clear, so the edge is not jagged. SDL
      # takes each corner of a triangle as eight floats: where it is, its red, green, blue and
      # opacity from 0 to 1, and where on a texture it is (none here). A box with square corners is
      # a plain rectangle, on whole pixels, with nothing to smooth: as triangles its see-through
      # colour would show where they overlap.
      def draw_box(box)
        if box.radius < 1
          @sdl.SDL_SetRenderDrawColor(@renderer, *box.color)
          return @sdl.SDL_RenderFillRect(@renderer, [box.x, box.y, box.width, box.height].pack("e4"))
        end

        ring = box_edge(box)
        red, green, blue, opacity = box.color.map { |part| part / 255.0 }
        corner = ->(x, y, alpha) { [x, y, red, green, blue, alpha, 0, 0] }
        points = [corner.call(box.x + (box.width / 2.0), box.y + (box.height / 2.0), opacity)]
        ring.each do |x, y, out_x, out_y|
          points << corner.call(x - (out_x / 2), y - (out_y / 2), opacity)
          points << corner.call(x + (out_x / 2), y + (out_y / 2), 0.0)
        end
        triangles = ring.each_index.flat_map do |at|
          inner = 1 + (2 * at)
          next_inner = 1 + (2 * ((at + 1) % ring.size))
          [0, inner, next_inner, inner, inner + 1, next_inner + 1, inner, next_inner + 1, next_inner]
        end
        @sdl.SDL_RenderGeometry(@renderer, nil, points.flatten.pack("e*"), points.size, triangles.pack("l*"),
                                triangles.size)
      end

      # The edge of +box+, a point at a time, each with which way is out from it: round the four
      # corners, top left first.
      def box_edge(box)
        radius = box.radius.clamp(0, [box.width, box.height].min / 2.0)
        steps = radius < 1 ? 1 : CORNER_STEPS
        middles = [[box.x + radius, box.y + radius, 180], [box.x + box.width - radius, box.y + radius, 270],
                   [box.x + box.width - radius, box.y + box.height - radius, 0],
                   [box.x + radius, box.y + box.height - radius, 90]]
        middles.flat_map do |middle_x, middle_y, from|
          (0..steps).map do |step|
            angle = (from + (90.0 * step / steps)) * Math::PI / 180
            [middle_x + (Math.cos(angle) * radius), middle_y + (Math.sin(angle) * radius), Math.cos(angle), Math.sin(angle)]
          end
        end
      end
    end
  end
end
