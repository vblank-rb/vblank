# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The Advance's fog, for a check of its cartridge against the interpreter. Its screen holds
        # a palette number in each pixel, so a face cannot fade a pixel at a time: each face takes
        # one shade of the fog, the one nearest the fog at its middle. The middle of a face of four
        # corners is halfway between its first and third; of any other, and of a triangle (which
        # can come as four, one given twice), the average of its corners. The shades of a colour
        # are the mixes of it with the fog in equal parts, or the nearest colours the screen has
        # (IR::Palette::FogFit).
        #
        # Given to the interpreter (Reference#fog_faces_with), which then paints each face as the
        # cartridge does.
        class FaceFogShades
          # One face's fog: every pixel's colour mixed by the face's one shade, wherever it is.
          OneShade = Data.define(:entries, :fog, :amount) do
            def color_at(color, _w)
              mixed = Fog.mix(color, fog, amount)
              entries.nil? || entries.include?(mixed) ? mixed : entries.min_by { |held| distance(held, mixed) }
            end

            private

            def distance(one, other)
              [0, 5, 10].sum { |at| (((one >> at) & 31) - ((other >> at) & 31))**2 }
            end
          end

          # The interpreter told how the Advance fogs +program+'s faces, where any of them fades.
          # Returns the interpreter.
          def self.tell(interpreter, program)
            return interpreter if program.walk.none? { |node| node.kind == :fill_face && node.fog }

            palette = IR::Palette.build(program, scopes: IR::Modes.resolve(program).buffered_scopes)
            interpreter.fog_faces_with(new(palette))
          end

          def initialize(palette)
            fit = palette.fog_fit
            # A screen that keeps a colour in every pixel has no palette of them: every mix shows.
            @entries = fit && palette.entries.freeze
            @shades = fit ? fit.shades : IR::Palette::MOST_FOG_SHADES
          end

          # The fog of the face whose corners are +corners+, +fog+ being Nodes::FillFace#fog, or
          # nil where the face takes no fog at all.
          def of(fog, corners)
            from, to, color = fog
            shade = shade_at(Reciprocals.distance(middle(corners)), from, to)
            OneShade.new(entries: @entries, fog: color, amount: shade * Fog::FULL / @shades) if shade.positive?
          end

          # One over the distance at the face's middle. Over a flat face it changes evenly across
          # the screen, so the average of the corners' is the middle's.
          def middle(corners)
            if corners.length == 4
              corners = triangle(corners) || (return (corners[0][4] >> 1) + (corners[2][4] >> 1))
            end

            (corners.sum { |corner| corner[4] >> 4 } / corners.length) << 4
          end

          # The three corners of a triangle that came as four, one given twice; nil for a face
          # with four of its own.
          def triangle(corners)
            return corners.values_at(0, 1, 2) if corners[2][0, 2] == corners[3][0, 2]

            corners.values_at(0, 1, 3) if corners[1][0, 2] == corners[2][0, 2]
          end

          # The shade nearest the fog at +distance+ ahead, 0 to the number of shades.
          def shade_at(distance, from, to)
            amount = Fog.amount(distance, from, Fog.distance_per_amount(from, to))
            ((amount * @shades) + (Fog::FULL / 2)) / Fog::FULL
          end
        end
      end
    end
  end
end
