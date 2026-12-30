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
        # ### The lines the maths chip's loop draws
        #
        # The loop has each corner's depth from the chip, in the units its points are packed in, so
        # it works the amount from that in one multiply (Reach), and the chip mixes the colour with
        # DPCS, or for a lit face with DCPL, which multiplies by the light and fades at once and
        # gives what GPF and INTPL give (psx-spx, "GTE Color Calculation Commands").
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

          # The most fog a corner takes: the fog's colour whole.
          FULL_AMOUNT = 0x80

          # How far up the slope of a Reach is moved, for its fraction.
          SLOPE_SHIFT = 16

          # A Gouraud quadrangle's command code, which the colour of a face the loop draws carries
          # in its top byte (psx-spx, "GPU Render Polygon Commands").
          QUADRANGLE_CODE = 0x3800_0000

          # Where a line's fog starts and how far on it is full, in the chip's units of depth, and
          # what each unit past the start adds to a corner's amount, moved up SLOPE_SHIFT.
          Reach = Data.define(:from, :span, :slope)

          # The Reach of fog from +from+ to +to+ (fractions with sixteen bits) for a shape whose
          # points are packed with +bits+ fraction bits.
          def self.reach(from, to, bits)
            span = [(Fog.distance_per_amount(from, to) * Fog::FULL) >> (16 - bits), 1].max
            Reach.new(from: from >> (16 - bits), span: span, slope: (FULL_AMOUNT << SLOPE_SHIFT) / span)
          end

          # A face's colour (+color+, fifteen bits) as a line the loop draws keeps it.
          def self.node_color_word(color) = (color_word(color) & 0xFF_FFFF) | QUADRANGLE_CODE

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

          # Fog from +from+ to +to+ as a loop's line works it out (.reach).
          def reach(from, to, bits) = FaceFog.reach(*ends(from, to), bits)

          # The amount at a corner +depth+ of the chip's ahead, in the fog +reach+.
          def amount_at(depth, reach)
            past = depth - reach.from
            return 0 if past <= 0
            return FULL_AMOUNT if past >= reach.span

            (past * reach.slope) >> SLOPE_SHIFT
          end

          # +corners+ ([x, y, amount, v, gray], gray nil on a face not lit) as a face of colour
          # +color+ in fog of colour +fog+ is drawn: [x, y, [red, green, blue]] for each.
          def mixed(corners, color, fog)
            amounts = triangle(corners.map { |corner| corner[2] })
            corners.zip(amounts).map do |(x, y, _, _, gray), amount|
              [x, y, self.color(color, fog, gray || FULL_GRAY, amount)]
            end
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
