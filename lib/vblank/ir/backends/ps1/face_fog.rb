# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # How a PlayStation fades a colour face into fog (IR::Fog), worked out in Ruby: what the
        # runtime does with the maths chip (Runtime::Faces), which the checked run holds it to,
        # pixel for pixel.
        #
        # ### The amount at a corner
        #
        # Each corner takes its own amount of fog, grown evenly with its distance, and the graphics
        # chip blends the corners' colours across the face (a Gouraud polygon). So a face is exact
        # at its corners and a blend between them.
        #
        # The maths chip can work the amount out too (its DQA and DQB registers), but its amount
        # grows with one over the distance, not with the distance, so far corners would take much
        # less fog than the game asked for. So the processor works each corner's amount from its
        # distance, and the chip only mixes the colours.
        #
        # ### One face, never cut
        #
        # A fogged face is sent as the one face it is, with no perspective: its corners are those of
        # the faces beside it, so no sky shows between them, and it takes the least work. The blend
        # goes straight across the screen, so a large face close to the viewer is foggier or clearer
        # inside than its distance says: that is this console's picture, as its games drew fog, and
        # a long road is made of short pieces.
        #
        # ### The mix
        #
        # Two of the chip's commands (psx-spx, "GTE General Purpose Interpolation" and "GTE
        # Interpolation"): GPF darkens the face's colour by the corner's light, and INTPL moves
        # that toward the far colour, which is the fog's, by the amount. A colour of fifteen bits
        # is given to the chip as eight a part, five moved up three, so that a face with no fog
        # shows exactly its own colour.
        class FaceFog
          # A face not lit is drawn at this light: its own colour as it is.
          FULL_GRAY = 0x80

          # A face's colour (+color+, fifteen bits) as the runtime keeps it: red, green and blue,
          # eight bits each, and a mark so that a black face is not taken for no fog.
          def self.color_word(color)
            red, green, blue = parts(color)
            0x0100_0000 | red | (green << 8) | (blue << 16)
          end

          # A fifteen-bit colour's red, green and blue as eight bits each.
          def self.parts(color) = [0, 5, 10].map { |at| ((color >> at) & 31) << 3 }

          # Where the fog starts and where it is full, as this model reads them.
          def ends(from, to) = [from, to]

          # The amount at a corner whose one over its distance is +w+, in fog from +from+ with
          # +per_amount+ of the distance to each of IR::Fog's parts: nought for none to 128, carried
          # in a corner's place across its picture, which a face of one colour has no other use for.
          def amount(w, from, per_amount)
            Fog.amount(Reciprocals.distance(w), from, per_amount) >> 1
          end

          # The face's corners as FacePieces takes them, from +corners+ as the list holds them
          # ([x, y, u, v, w, light]), each with its amount for its place across the picture.
          def face(corners, from, per_amount)
            corners.map { |x, y, _, _, w, light| [x, y, amount(w, from, per_amount) << 16, 0, w, light] }
          end

          # The amounts a triangle's three corners are drawn with.
          def triangle(amounts) = amounts

          # The red, green and blue, eight bits each, of a corner of a face of colour +color+ lit by
          # +gray+ (FULL_GRAY for none) with +amount+ of fog of colour +fog+ (both fifteen bits).
          def color(color, fog, gray, amount)
            FaceFog.parts(color).zip(FaceFog.parts(fog)).map do |own, far|
              lit = ((gray << 5) * (own << 4)) >> 12
              mixed = ((((far << 4) - lit) * (amount << 5)) + (lit << 12)) >> 12
              (mixed >> 4).clamp(0, 0xFF)
            end
          end
        end
      end
    end
  end
end
