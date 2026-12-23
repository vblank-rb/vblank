# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # The shapes a stretched column of a picture (`draw_column_at`) is drawn as on a
        # PlayStation: which rows of the screen each covers and which rows of its texture each runs
        # through. The runtime works the same sums out as the game runs (Runtime::Columns), and the
        # checked run works them out here and fills the shapes as the graphics chip does
        # (PolygonFill), so the two pictures are compared pixel for pixel.
        #
        # ### One shape a column
        #
        # The chip stretches a picture only by filling a shape with it, so a column is a textured
        # quad as wide as the column and as tall (GP0 2Dh; psx-spx, "GPU Render Polygon Commands";
        # psx-spx, "GPU Rendering Attributes" for the texture page it names). The processor works
        # out four corners and touches no pixel.
        #
        # Which row of the picture a screen row shows is then the chip's to decide. It steps down
        # the texture by a slope with twelve bits of fraction, from half a texel past the corner
        # (PolygonFill says the rule, as Beetle PSX has it). The interpreter steps with sixteen
        # bits, from the row's start. So a screen row can show the picture row before or after the
        # interpreter's, and never one further.
        #
        # ### Why the texture is upside down
        #
        # The half texel rounds a place down the texture to the nearest row. In a texture stored
        # upside down, the corners running from its last row up to its first, the same rounding goes
        # the other way across the picture: a screen row then shows the interpreter's picture row
        # wherever it starts no more than half a row into one, and the next where it starts later.
        # So a picture row starts half a row before the interpreter's does. A column as tall as its
        # picture, or twice as tall, shows the interpreter's rows exactly. It costs nothing: the
        # same texture, stored in the other order, with one row more (#source_row).
        #
        # ### Tall columns
        #
        # A shape is at most 511 rows tall, so a column taller than that is drawn from the first
        # picture row on the screen to the last, whose edges the drawing area clips. A column so
        # tall that even that is past the limit shows only a few picture rows, and each is a shape
        # of its own, starting half a row early as a single shape would start it.
        #
        # ### Tall pictures
        #
        # A picture of more than 255 rows is kept in bands of 128, since a corner of a shape names a
        # row in eight bits, and a band is a shape of its own. Each band's shape starts at the
        # picture row its first screen row shows and steps at the column's rate.
        module ColumnShapes
          # A picture this tall or less is one texture; a taller one is cut into bands.
          MOST_ROWS_IN_ONE_BAND = 255
          BAND_ROWS = 128
          # How wide a texture's piece is, a power of two so the runtime finds a column's piece by a
          # shift.
          PIECE_TEXELS = 128
          PIECE_SHIFT = 7
          # The most rows from the top of a shape to its bottom the chip draws (psx-spx, "Polygon
          # size").
          CHIP_ROWS = 511
          # The fraction bits of the interpreter's step down a picture (Reference::FIXED).
          STEP_BITS = 16
          # Just under half a picture row: added to a place down the picture, it rounds it as the
          # half texel rounds a shape's, a half going down.
          ROUNDING = (1 << (STEP_BITS - 1)) - 1

          # One shape: the screen columns it covers (+right+ one past the last), its top row and the
          # row past its bottom, the picture column it shows, the band of the picture it is drawn
          # from (the band's first row), and the rows of the band's texture its top and bottom
          # corners name.
          Quad = Data.define(:left, :right, :top, :bottom, :slice, :band, :top_v, :bottom_v) do
            # The corners as the runtime sends them, [x, y, u, v] each: top right, top left, bottom
            # right, bottom left. The chip fills the first three and then the last three, and both
            # start their sums from the top left corner, so a row shows one picture row right across
            # the column.
            def corners
              [[right, top, slice, top_v], [left, top, slice, top_v], [right, bottom, slice, bottom_v], [left, bottom, slice, bottom_v]]
            end
          end

          module_function

          def band_rows(picture_height) = picture_height <= MOST_ROWS_IN_ONE_BAND ? picture_height : BAND_ROWS

          # The row of the picture that row +row+ of a band's texture holds, for the band of +rows+
          # rows starting at picture row +band+. The band is upside down: row +rows+ of the texture
          # is the band's first, row 1 its last, and row 0 the picture row after it, or the
          # picture's last where there is none.
          def source_row(row, band:, rows:, picture_height:)
            row.zero? ? [band + rows, picture_height - 1].min : band + rows - row
          end

          # The shapes of column +slice+ of a picture +picture_height+ rows tall, drawn +height+
          # rows tall and +width+ wide at (+x+, +top+), inside +area+ ([left, top, right,
          # bottom], the last two one past the last, on the screen).
          def quads(picture_height:, slice:, x:, top:, height:, width:, area:)
            left, first_row, right, end_row = area
            return [] if height <= 0

            across = [x, left].max...[x + width, right].min
            # The rows of the column that show, counted from its own top.
            shown = [first_row - top, 0].max...[height, end_row - top].min
            return [] if across.size.zero? || shown.size.zero?

            Column.new(picture_height: picture_height, slice: slice, height: height, top: top,
                       across: across, shown: shown).quads
          end

          # One column being cut into its shapes.
          Column = Data.define(:picture_height, :slice, :height, :top, :across, :shown) do
            def quads
              band_height = ColumnShapes.band_rows(picture_height)
              (0...picture_height).step(band_height).flat_map { |band| band_quads(band, [band_height, picture_height - band].min) }
            end

            private

            # How far down the picture a row of the column steps, as the interpreter has it.
            def step = (picture_height << STEP_BITS) / height

            def source(row) = [(row * step) >> STEP_BITS, picture_height - 1].min

            # The picture row a shape shows at a row of the column, rounded as the half texel rounds
            # it.
            def rounded_source(row) = [((row * step) + ROUNDING) >> STEP_BITS, picture_height - 1].min

            # The first row of the column that shows picture row +picture_row+ or one below it.
            def first_row_showing(picture_row)
              return 0 if picture_row.zero?
              return height if step.zero?

              [((picture_row << STEP_BITS) + step - 1) / step, height].min
            end

            # The same, for #rounded_source.
            def first_row_rounding_to(picture_row)
              return 0 if picture_row.zero?

              [((picture_row << STEP_BITS) - ROUNDING + step - 1) / step, height].min
            end

            def band_quads(band, rows)
              first = first_row_showing(band)
              past = band + rows == picture_height ? height : first_row_showing(band + rows)
              from = [shown.begin, first].max
              to = [shown.end, past].min
              return [] if from >= to
              return whole_band(band, rows, first, past) if past - first <= CHIP_ROWS

              end_v = band + rows
              first_source = source(from)
              past_source = source(to - 1) + 1
              window_top = first_row_showing(first_source)
              window_bottom = [first_row_showing(past_source), past].min
              if window_bottom - window_top <= CHIP_ROWS
                return [quad(band, window_top, window_bottom, end_v - first_source, end_v - past_source)]
              end

              rows_apart(band, end_v, from, to)
            end

            # A band that fits the chip, from its first row to its last. Its top corners name the
            # picture row the first row shows, and its bottom ones the row the column has reached by
            # the end, so the chip steps down it at the column's rate. A column drawn small steps
            # over several picture rows a screen row, and can reach past the rows the band's texture
            # holds: then the last screen row is a shape of its own.
            def whole_band(band, rows, first, past)
              end_v = band + rows
              top_v = end_v - source(first)
              bottom_source = end_v == picture_height ? end_v : source(past)
              return [quad(band, first, past, top_v, end_v - bottom_source)] if bottom_source <= end_v

              last = past - 1
              last_v = end_v - source(last)
              above = quad(band, first, last, top_v, last_v) if last > first
              [above, quad(band, last, past, last_v, last_v)].compact
            end

            # A band of a column too tall for any one shape: each picture row on the screen is a
            # shape of one texture row, starting where a shape would have started it.
            def rows_apart(band, end_v, from, to)
              last_picture_row = rounded_source(to - 1)
              (rounded_source(from)..last_picture_row).filter_map do |picture_row|
                upper = [first_row_rounding_to(picture_row), from].max
                lower = picture_row == last_picture_row ? to : [first_row_rounding_to(picture_row + 1), to].min
                quad(band, upper, lower, end_v - picture_row, end_v - picture_row) if upper < lower
              end
            end

            def quad(band, upper, lower, top_v, bottom_v)
              Quad.new(left: across.begin, right: across.end, top: top + upper, bottom: top + lower, slice: slice, band: band,
                       top_v: top_v, bottom_v: bottom_v)
            end
          end
        end
      end
    end
  end
end
