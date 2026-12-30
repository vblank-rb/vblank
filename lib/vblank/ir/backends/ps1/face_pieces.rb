# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # What the processor sends the graphics chip for one face of a place, worked out in Ruby the way
        # Runtime::Faces works it out in MIPS, number for number. The runtime is held to this: the
        # PlayStation's checked run draws what these triangles make, by the chip's own rules
        # (PS1::PolygonFill), and compares that with what the chip drew in the emulator,
        # every pixel. So this file is the plain statement of the routine, and the MIPS is the same
        # sums again.
        #
        # Why a face is cut before the chip sees it. The chip fills a textured triangle by itself, fast,
        # but it has limits the interpreter's fill does not have:
        #
        # - a corner is a whole pixel, at most 1023 pixels across from the others and 511 down, or the
        #   chip leaves the triangle out (psx-spx, "GPU Render Polygon Commands"); and a face cut at the
        #   near limit has corners up to 2048 pixels off the screen;
        # - a corner's place on the picture is a byte each way, 0 to 255, and the chip steps straight
        #   from one corner's to the next with no wrap of its own;
        # - it has no perspective: the place on the picture steps evenly across the triangle.
        #
        # So the face is cut, on the processor, into pieces the chip can draw:
        #
        # 1. CLIPPED to the clip box, so every corner then lies in it; a face already inside it is not
        #    clipped (#sent_unclipped?). The box is the screen, or one wider that the chip can still draw
        #    a triangle across (#sent_unclipped? says why it may be wider). The face is held to its
        #    window (`window:`, `inside`, and always the screen) by the chip's drawing area, set to it,
        #    never by cutting it, so through any window the chip fills each pixel from the same triangles
        #    as on the whole screen.
        # 2. In perspective, cut into cells, along rows and columns from its top left corner, their width
        #    and height the face's own (#cell_side_shifts): small where it is near and at a slant, narrow
        #    the way its nearness changes, and none at all for most faces far off or seen straight on. Each new corner's place on the picture is worked out
        #    exactly (the place over the distance, times the distance, as Reference#place_in_perspective
        #    does), and the chip steps straight between. That is how the console's own games drew a near
        #    wall. The face is cut into strips along its rows' lines (#each_strip), and each strip into
        #    cells by walking its edges across it (#each_cell_in_strip), not by cutting it again.
        # 3. Cut where the picture would run past a BYTE: a piece whose place on the picture spans more
        #    than 256 is cut at 256 past its least, as often as it takes. The picture repeats by the
        #    chip's texture window (GP0 E2h), so each piece's places are moved by whole pictures to
        #    start between 0 and the picture's size.
        # 4. SENT as a fan of triangles from the piece's first corner, each corner rounded to the
        #    nearest whole pixel; a triangle with no area is left out (the chip draws nothing of one).
        #
        # A face lit by a shading is shaded by the chip, as the console's own games lit their walls: each
        # corner of a triangle carries a colour, the chip steps it across the triangle as it steps the
        # place on the picture, and multiplies each texel's red, green and blue by it (GP0 34h, a shaded
        # textured triangle; 80h is the texel as it is, nought is black). A corner's colour comes from its
        # light, as bright as a shading that darkens evenly makes the level the light starts
        # (#light_floor, #corner_color). So a lit face is cut no more than an unlit one, however many
        # levels its shading has and however steeply its light falls across it. Between the corners the
        # light changes smoothly, not a level at a time, so a pixel is within a level of the brightness
        # the shading gives it; and the chip scales red, green and blue alike, so a shading that does
        # anything else to a colour than darken it (a tint, a fog) is drawn as the colour darkened.
        #
        # A corner is NUMBERS numbers, by these places: X and Y, in sixteenths of a pixel; U_SOURCE,
        # V_SOURCE and NEARNESS, what the place on the picture is worked out from (without perspective
        # u and v themselves, with sixteen fraction bits, and no nearness; in perspective u and v over
        # the distance and one over the distance, as Reference::FaceEdges.in_perspective has them);
        # TEXEL_U, TEXEL_V, the whole texel the corner sends; and SHADE, a lit face's colour with sixteen
        # bits of fraction (#corner_from_list), and nought on a face that is not lit. Every sum is IR::Int32's,
        # so it wraps where the processor's does.
        #
        # Where a cut crosses an edge, the new corner is worked out once, from the end of the edge
        # below the line towards the end above it, and given to both sides; so the two pieces on either
        # side of a line share their corners to the bit and the chip leaves no crack between them.
        module FacePieces
          X = 0
          Y = 1
          U_SOURCE = 2
          V_SOURCE = 3
          NEARNESS = 4
          TEXEL_U = 5
          TEXEL_V = 6
          SHADE = 7
          NUMBERS = 8
          # After the numbers, a corner a cut across the screen made keeps the two ends of the edge it was
          # worked out from (#crossing_on_edge): the end below its line and the other. A corner of the face
          # has neither.
          EDGE_START = NUMBERS
          EDGE_END = NUMBERS + 1
          # The numbers a cut across the screen steps (#corner_between): x and y (the one cut on is then
          # the line), and what the texel is worked out from; the texel is worked out afresh.
          SCREEN_CUT_NUMBERS = [X, Y, U_SOURCE, V_SOURCE, NEARNESS, SHADE].freeze
          # The numbers a cut on the picture steps.
          LATE_CUT_NUMBERS = [X, Y, TEXEL_U, TEXEL_V, SHADE].freeze

          # A corner's colour at the brightest light: the texel as it is (#corner_color).
          FULL_COLOR = 0x80

          # The most corners a piece keeps: a face's eight, one more for each of the four clipping
          # edges, the two lines of a cell it is cut by each way and a cut each way on the picture,
          # with room over. A face that is not flat can cross a line more often than a flat one; past
          # this many, a piece keeps its first ones.
          MOST_CORNERS = 24

          # The sides a cell a face in perspective is cut into may have each way, as powers of two
          # of pixels (#cell_side_shifts): from the least, 8, to the most, 1,024. The most is longer
          # than any face the chip is sent, clipped to a box 1,023 wide (MOST_TRIANGLE_WIDTH) and
          # 511 tall, so a face given it that way is not cut that way at all. A face that is one
          # cell is therefore sent whole, however much of that box it covers.
          LEAST_CELL_SHIFT = 3
          MOST_CELL_SHIFT = 10

          # How far the place on the picture a cell shows may be off on the screen by #cell_side_shifts'
          # sum, as a power of two of pixels: four, and two for a face the interpreter works out at every
          # pixel. The sum is an estimate, and four by it keeps a near wall at a slant within the two
          # texels the corners' whole texels leave it (the face-pieces test's turning wall).
          OFF_PIXELS_SHIFT = 2
          EVERY_PIXEL_OFF_PIXELS_SHIFT = 1

          # A corner's nearness past the least of its face, as a share of that least (#nearness_slopes), is
          # kept with this many bits of fraction and held to MOST_NEARNESS_CHANGE, sixteen times the least.
          NEARNESS_CHANGE_BITS = 8
          MOST_NEARNESS_CHANGE = 16 << NEARNESS_CHANGE_BITS

          # How fast that share changes a pixel across a face and down it (#nearness_slopes) is kept with
          # this many bits of fraction, more than the shares have, since a far face's slope is a small
          # share; and held to MOST_SLOPE, sixteen times the least a pixel: a face changing that fast is
          # cut into the least cells on any screen. The corners' places are taken in quarters of a pixel
          # (PLACE_SHIFT moves sixteenths down to them), which keeps the sums inside a word.
          SLOPE_BITS = 12
          MOST_SLOPE = 16 << SLOPE_BITS
          PLACE_SHIFT = 2
          # How far Newell's sums are moved up before the divide makes them slopes with SLOPE_BITS.
          SLOPE_SHIFT = SLOPE_BITS - NEARNESS_CHANGE_BITS + 4 - PLACE_SHIFT

          # The most a triangle's corners may be apart, across and down, for the chip to draw it
          # (psx-spx, "GPU Render Polygon Commands"), and so the widest and tallest clip box.
          MOST_TRIANGLE_WIDTH = 1023
          MOST_TRIANGLE_HEIGHT = 511

          # Must hold for #nearness_slopes: Newell's sum over a face in the widest clip box, its
          # places in quarter pixels and its shares held, moved up SLOPE_SHIFT places, stays a
          # positive word. The sum is twice an area, the places one way by the shares, so at most
          # twice the box's width by the most share; the sums on the way to it may wrap, which
          # leaves it the same. It fits by about a part in a thousand: a box a pixel wider would
          # not.
          box_places = (MOST_TRIANGLE_WIDTH * 16) >> PLACE_SHIFT
          unless ((2 * MOST_NEARNESS_CHANGE * box_places) << SLOPE_SHIFT) < (1 << 31)
            raise "a face's Newell sums overflow a word"
          end
          # Must hold for #cell_side_shifts: a slope times the most side each way, added, stays a
          # positive word.
          raise "a cell's sum overflows a word" unless (2 * MOST_SLOPE) << MOST_CELL_SHIFT < (1 << 31)

          # The bits of fraction in the share of an edge a cut is along.
          SHARE_BITS = 14

          # How many pieces can wait to be cut on the picture at once. Past this, a further one is left
          # out, as the runtime's room for them is.
          MOST_WAITING = 8

          # How far a piece's place on the picture may run: a byte's worth past its least.
          PICTURE_REACH = 256

          # The screen every PlayStation build draws on, in pixels.
          SCREEN_WIDTH, SCREEN_HEIGHT = Console::PLAYSTATION.screen_size

          # The clip box that is the screen itself: [left, top, right, bottom] in
          # pixels, the lines a face is cut at, each of which a corner may lie on.
          SCREEN_BOX = [0, 0, SCREEN_WIDTH, SCREEN_HEIGHT].freeze

          # One triangle as the chip is sent it: three corners [x, y, u, v], x and y whole pixels on the
          # screen, u and v the texel in the picture's page, and on a lit face (+shaded+) a fifth, the
          # corner's colour (#corner_color).
          Triangle = Data.define(:corners, :shaded)

          module_function

          # The triangles one face is sent as, in the order they are sent:
          # +corners+ the face's corners as the list holds them
          # ([x, y, u, v, w, light] each), +edges+ its window, [left, top, right,
          # bottom] already held to the screen and the area drawing is held to,
          # +spans+ the face's perspective, the picture's +width+ and +height+,
          # the +levels+ of the shading it is lit by (nought: not lit; how many
          # there are does not matter to the chip's shading), and the clip +box+
          # it is cut to. A +bordered+ picture (PlaceFaces#bordered_pictures) is never moved on.
          def triangles(corners:, edges:, spans:, width:, height:, levels: 0, box: SCREEN_BOX, bordered: false)
            left, top, right, bottom = edges
            return [] if left >= right || top >= bottom

            face = corners.map { |corner| corner_from_list(*corner.first(Nodes::FillFace::CORNER_NUMBERS), spans, levels) }
            unless sent_unclipped?(face, box)
              left_line, top_line, right_line, bottom_line = box.map { |line| line * 16 }
              face = keep_side(face, X, left_line, :above, spans)
              face = keep_side(face, X, right_line, :below, spans)
              face = keep_side(face, Y, top_line, :above, spans)
              face = keep_side(face, Y, bottom_line, :below, spans)
            end
            return [] if face.length < 3

            sent = []
            each_cell(face, spans, edges) do |piece|
              send_cut_on_picture(piece, width, height, levels, sent, bordered: bordered)
            end
            sent
          end

          # Whether +face+ is sent without being clipped to the clip +box+ (step 1 of the module's
          # note): every corner in it. Every triangle of it is then inside what the chip draws, and
          # the chip's drawing area, set to the face's window, holds its pixels to it, as the
          # console's own games left a polygon on the screen to the chip. Clipping it would keep
          # every corner and make none.
          #
          # A box wider than the screen is as good while the chip can still draw across it: it takes
          # a corner as eleven signed bits and leaves out a triangle wider than 1023 pixels or
          # taller than 511 (psx-spx, "GPU Render Polygon Commands"). An edge inside the box is
          # never cut, so two faces sharing it send the chip the same two corners for it.
          #
          # Why the box and never the face's edges. A face is cut into pieces at the same corners
          # however small its window, so the chip fills each pixel inside the window from the same
          # triangles as on the whole screen, and the drawing area only leaves out the pixels past
          # it. Clipped to a window, the face would be cut along the window's sides into other
          # triangles, each corner rounded to a whole pixel and given a whole texel of its own, and
          # its cells would start at the clipped face's corner: the chip would then take a pixel or
          # a texel beside the whole screen's at the window's edge. A face's cell lying wholly
          # outside the edges is still left out before it is sent (#each_cell).
          def sent_unclipped?(face, box)
            left, top, right, bottom = box
            [[X, left, right], [Y, top, bottom]].all? do |number, low, high|
              least, most = face.map { |corner| corner[number] }.minmax
              least >= low * 16 && most <= high * 16
            end
          end

          # How big the cells are that a face in perspective is cut into, a side each way: [across, down],
          # each a power of two of pixels from LEAST_CELL_SHIFT to MOST_CELL_SHIFT, for +face+ as clipped.
          #
          # The chip steps the place on the picture straight across a cell, where the true place steps with
          # one over the nearness; so the cell shows its picture shifted most where the nearness changes
          # most across it, and the more the bigger it is. Nearness changes evenly across the screen, by a
          # share rx of the face's least a pixel across and ry a pixel down (#nearness_slopes). A cell sx
          # across and sy down is sent as two triangles, split along its diagonal, and its picture is
          # furthest off at the middle of that diagonal: by about (rx * sx + ry * sy) * max(sx, sy) / 4
          # pixels. That is why a cell is not simply long the way the nearness does not change: on a wall
          # down the viewer's side, the nearness changes only across, and yet a cell as tall as the wall
          # shows its picture's top and bottom where its left and right sides' heights put them, which
          # differ by the change across it.
          #
          # So each pair of sides keeping that within OFF_PIXELS_SHIFT's pixels is a choice, and the pair
          # is the one cutting the face into the fewest cells, counted as the rows its height makes times
          # the columns its width makes; the first found where two make as few, from the tallest cells
          # down. A side past the face's own reach that way cuts nothing, and counts as the reach. A floor,
          # whose nearness changes down the screen, is cut into wide cells; a wall at the viewer's side into
          # tall narrow ones; a far wall at a slant into columns only.
          #
          # First, the whole face. A face whose nearness changes by a share c of its least across it, and
          # whose longer reach is e pixels, is off by about c * e / 4 pixels sent as it is; within the
          # pixels allowed, it is one cell, and nothing more is worked out. That is most of a place's faces,
          # a few pixels big or far off, and it costs one divide (Runtime::Faces's rt_face_one_cell, which a
          # face sent straight from its corners asks too).
          #
          # The console's own games cut along the way the depth does not change, too, to the limit:
          # PlayStation Doom drew a wall as columns a pixel wide and a floor as rows a pixel high, each at
          # one depth, so with no error at all (PsyDoom's R_DrawWallPiece and R_DrawFlatSpans). Its walls
          # stand upright and its view never tilts, and a column cost it a divide and one triangle. A cell
          # here can lie any way and costs the processor a cut, so the cells are as big as the error
          # allows, not a pixel.
          #
          # Every sum is IR::Int32's, and powers of two are shifts, as the runtime has them
          # (rt_face_cell_sides, Runtime::Faces#emit_cell_sides_routine). The slopes have SLOPE_BITS of
          # fraction, so (rx * sx + ry * sy) * max(sx, sy), sides in whole pixels, is held to 4 times the
          # pixels allowed with those bits. A sum past that before it is multiplied by the longer side
          # fails at once, which keeps the product inside a word.
          def cell_side_shifts(face, spans)
            return [MOST_CELL_SHIFT, MOST_CELL_SHIFT] if one_cell?(face, spans)

            across, down = reach(face)
            off = off_pixels_shift(spans)
            slope_x, slope_y = nearness_slopes(face)
            bound = Int32.shift_left(1, SLOPE_BITS + 2 + off)
            within = lambda do |across_shift, down_shift|
              side_x = [Int32.shift_left(1, across_shift), Int32.shift_right(across, 4)].min
              side_y = [Int32.shift_left(1, down_shift), Int32.shift_right(down, 4)].min
              sum = Int32.add(Int32.mul(slope_x, side_x), Int32.mul(slope_y, side_y))
              sum <= bound && Int32.mul(sum, [side_x, side_y].max) <= bound
            end
            best = nil
            fewest = nil
            widest = covering_shift(across)
            across_shift = LEAST_CELL_SHIFT
            covering_shift(down).downto(LEAST_CELL_SHIFT) do |down_shift|
              across_shift += 1 while across_shift < widest && within.call(across_shift + 1, down_shift)
              next unless within.call(across_shift, down_shift)

              cells = Int32.mul(cells_along(across, across_shift), cells_along(down, down_shift))
              if fewest.nil? || cells < fewest
                fewest = cells
                best = [across_shift, down_shift]
              end
              # One column, and lower cells only make more rows.
              break if across_shift == widest
            end
            best || [LEAST_CELL_SHIFT, LEAST_CELL_SHIFT]
          end

          # Is +face+ one cell, sent as it is (#cell_side_shifts's first question)?
          def one_cell?(face, spans)
            longer = Int32.shift_right(reach(face).max, 4)
            allowed = Int32.shift_left(1, NEARNESS_CHANGE_BITS + 2 + off_pixels_shift(spans))
            Int32.mul(nearness_change(face), longer) <= allowed
          end

          # How far the corners of +face+ reach, across and down, in sixteenths.
          def reach(face)
            [X, Y].map do |number|
              least, most = face.map { |corner| corner[number] }.minmax
              Int32.sub(most, least)
            end
          end

          # How many pixels a picture in perspective with +spans+ may be off by, as a power of two.
          def off_pixels_shift(spans) = spans == 1 ? EVERY_PIXEL_OFF_PIXELS_SHIFT : OFF_PIXELS_SHIFT

          # The least shift, from LEAST_CELL_SHIFT to MOST_CELL_SHIFT, whose side cuts a reach of +reach+
          # sixteenths into one cell (#cells_along). A greater one cuts it the same way, and its side, held
          # to the reach, is the same: so #cell_side_shifts looks no further.
          def covering_shift(reach)
            shift = LEAST_CELL_SHIFT
            shift += 1 while shift < MOST_CELL_SHIFT && cells_along(reach, shift) > 1
            shift
          end

          # How much the nearness changes across +face+, as a share of its least, with NEARNESS_CHANGE_BITS
          # of fraction and held to MOST_NEARNESS_CHANGE: the most less the least, over the least moved down
          # by those bits (one at the least).
          def nearness_change(face)
            least, most = face.map { |corner| corner[NEARNESS] }.minmax
            over = [Int32.shift_right(least, NEARNESS_CHANGE_BITS), 1].max
            [Int32.div(Int32.sub(most, least), over), MOST_NEARNESS_CHANGE].min
          end

          # How many cells of side 2 ** +shift+ pixels a reach of +reach+ sixteenths is cut into: one more
          # than the lines strictly inside it, at whole sides from its least (#each_strip).
          def cells_along(reach, shift) = Int32.add(Int32.shift_right(Int32.sub(reach, 1), shift + 4), 1)

          # How fast the nearness changes across +face+ AND DOWN IT: [rx, ry], a share of its least a pixel,
          # with SLOPE_BITS of fraction, each held to MOST_SLOPE.
          #
          # Each corner's nearness is taken as a share of the least past it, e = (w - least) over
          # the least moved down by NEARNESS_CHANGE_BITS (one at the least), held to
          # MOST_NEARNESS_CHANGE. Over a flat face e is a plane over the screen, and its slopes are
          # the plane's: by Newell's sums round the corners, nx = the sum of y e' - y' e, ny of e x'
          # - e' x and nz of x y' - x' y (twice the face's area), each corner and the next, the
          # slopes -nx / nz and -ny / nz. The places are the corners' in quarter pixels
          # (PLACE_SHIFT), in the clip box once the face is clipped. In the widest box every sum
          # still comes out inside a word (the check at the top of the module). A face of no area
          # has no slope.
          def nearness_slopes(face)
            least = face.map { |corner| corner[NEARNESS] }.min
            over = [Int32.shift_right(least, NEARNESS_CHANGE_BITS), 1].max
            corners = face.map do |corner|
              [Int32.shift_right(corner[X], PLACE_SHIFT), Int32.shift_right(corner[Y], PLACE_SHIFT),
               [Int32.div(Int32.sub(corner[NEARNESS], least), over), MOST_NEARNESS_CHANGE].min]
            end
            nx = ny = nz = 0
            corners.each_with_index do |(x, y, e), at|
              x2, y2, e2 = corners[(at + 1) % corners.length]
              nx = Int32.add(nx, Int32.sub(Int32.mul(y, e2), Int32.mul(y2, e)))
              ny = Int32.add(ny, Int32.sub(Int32.mul(e, x2), Int32.mul(e2, x)))
              nz = Int32.add(nz, Int32.sub(Int32.mul(x, y2), Int32.mul(x2, y)))
            end
            return [0, 0] if nz.zero?

            area = magnitude(nz)
            [nx, ny].map do |n|
              slope = Int32.div(Int32.shift_left(magnitude(n), SLOPE_SHIFT), area)
              slope.negative? || slope > MOST_SLOPE ? MOST_SLOPE : slope
            end
          end

          # +number+ without its sign, as a word: the least word stays itself.
          def magnitude(number) = number.negative? ? Int32.sub(0, number) : number

          # The corner a face's corner becomes (see the module's note). On a lit face (+levels+ not nought)
          # its shade is its colour with sixteen bits of fraction: its light held to nought to
          # FillFace::LIGHTEST, times FULL_COLOR, and the light floor added (#light_floor).
          def corner_from_list(x, y, u, v, w, light, spans, levels)
            shade = corner_shade(light, levels)
            corner = if spans == Nodes::FillFace::PERSPECTIVE_NONE
                       [x, y, u, v, 0, 0, 0, shade]
                     else
                       [x, y, Int32.mul_fix(u, w, 28), Int32.mul_fix(v, w, 28), w, 0, 0, shade]
                     end
            set_texel!(corner, spans)
          end

          # The whole texel at +corner+, into its u and v: without perspective u and v's whole
          # parts; in perspective the place over the distance times the distance
          # (Reciprocals.distance).
          def set_texel!(corner, spans)
            if spans == Nodes::FillFace::PERSPECTIVE_NONE
              corner[TEXEL_U] = Int32.shift_right(corner[U_SOURCE], 16)
              corner[TEXEL_V] = Int32.shift_right(corner[V_SOURCE], 16)
            else
              distance = Reciprocals.distance(corner[NEARNESS])
              corner[TEXEL_U] = Int32.shift_right(Int32.mul_fix(corner[U_SOURCE], distance, 14), 16)
              corner[TEXEL_V] = Int32.shift_right(Int32.mul_fix(corner[V_SOURCE], distance, 14), 16)
            end
            corner
          end

          # +piece+ cut at +line+ on +number+, and the side :above (number at or past the line) or :below
          # (at or before it) kept.
          def keep_side(piece, number, line, side, spans)
            below, above = cut(piece, number, line, spans)
            side == :above ? above : below
          end

          # +piece+ cut at +line+ on +number+ (X or Y: a line across the screen; TEXEL_U or TEXEL_V: a line on the
          # picture): [the part at or before the line, the part at or past it]. A corner on the line is
          # in both. +spans+ sets how a corner made on a screen line has its texel worked out.
          def cut(piece, number, line, spans)
            below = []
            above = []
            piece.each_with_index do |from, at|
              to = piece[(at + 1) % piece.length]
              from_side = Int32.sub(from[number], line)
              to_side = Int32.sub(to[number], line)
              add_corner(below, from) unless from_side.positive?
              add_corner(above, from) unless from_side.negative?
              next unless (from_side.negative? && to_side.positive?) || (from_side.positive? && to_side.negative?)

              made = if [X, Y].include?(number)
                       crossing_on_edge(from, to, from_side, number, line, spans)
                     else
                       corner_between(from, to, from_side, to_side, number, line, spans)
                     end
              add_corner(below, made)
              add_corner(above, made)
            end
            [below, above]
          end

          # Where a cut across the screen crosses the edge from +from+ to +to+, worked out from the edge it
          # is part of, so the same wherever the cuts before it fell (#corner_between from the end below
          # the line).
          #
          # A cut keeps the part of an edge past its line, from the corner it made to the edge's far end.
          # Stepped from that corner, the next line's corner on the edge would carry the first one's
          # rounding, and the corner a line makes would depend on every line cut before it: a face cut
          # straight at a line around its window (#each_strip) would then not have the corners the whole
          # screen's cuts give it. So each corner a cut makes keeps the two ends of the edge it was worked
          # out from (EDGE_START, the end below its line, and EDGE_END), and an edge from it to that same
          # far end is stepped from EDGE_START instead: whatever line it is cut at, after whatever cuts, a
          # corner on one edge is worked out from the same two ends.
          def crossing_on_edge(from, to, from_side, number, line, spans)
            start, finish = from_side.negative? ? [from, to] : [to, from]
            start = start[EDGE_START] if start[EDGE_END].equal?(finish)
            made = stepped_corner(start, finish, Int32.sub(start[number], line), Int32.sub(finish[number], line), number, line, spans)
            made[EDGE_START] = start
            made[EDGE_END] = finish
            made
          end

          def add_corner(piece, corner) = (piece << corner if piece.length < MOST_CORNERS)

          # Where the edge from +from+ to +to+ crosses the line: every number stepped the same share of the
          # way along from the end below the line, the share with SHARE_BITS of fraction; then the number
          # cut on set to the line itself, and, for a line across the screen, the texel worked out there.
          #
          # Only what is read again is stepped, the rest left as the start's. On a line across the screen
          # the texel is worked out afresh, so it is not stepped (SCREEN_CUT_NUMBERS). A cut on the picture
          # comes after every cut across the screen, so nothing reads U_SOURCE, V_SOURCE or NEARNESS again
          # (LATE_CUT_NUMBERS). Each multiply left out is one the runtime spares a corner.
          def corner_between(from, to, from_side, to_side, number, line, spans)
            start, finish, start_side, finish_side = from_side.negative? ? [from, to, from_side, to_side] : [to, from, to_side, from_side]
            stepped_corner(start, finish, start_side, finish_side, number, line, spans)
          end

          # The corner #corner_between makes, stepped from +start+, the end below the line, to +finish+.
          def stepped_corner(start, finish, start_side, finish_side, number, line, spans)
            share = Int32.div(Int32.shift_left(Int32.sub(0, start_side), SHARE_BITS), Int32.sub(finish_side, start_side))
            stepped = [X, Y].include?(number) ? SCREEN_CUT_NUMBERS : LATE_CUT_NUMBERS
            made = Array.new(NUMBERS) do |part|
              next start[part] unless stepped.include?(part)

              Int32.add(start[part], Int32.mul_fix(Int32.sub(finish[part], start[part]), share, SHARE_BITS))
            end
            made[number] = line
            [X, Y].include?(number) ? set_texel!(made, spans) : made
          end

          # Each piece of +face+ in turn: the face itself without perspective; in perspective, the face cut
          # along a row's line every cell's height (#cell_side_shifts) from its top corner, top down, and
          # each strip into its cells along the columns' lines, every cell's width, from its leftmost
          # corner, left to right (#each_cell_in_strip).
          #
          # The cells start at the face's own corner, not at the screen's: a face of a far room is a
          # few cells wide, and lined up on the screen it would cross a line wherever it fell,
          # however small, and be sent in two pieces or four. Every strip of a face is cut along the
          # same columns, so a corner made on the line between two strips is a corner of the pieces on
          # both sides, and the chip leaves no crack between them.
          #
          # Cells outside the face's +edges+ ([left, top, right, bottom], in pixels) are not made at all. The
          # cells' sides and their lines are the whole face's on the screen, whatever its edges, so every
          # cell inside them is the one the whole screen makes. The face is cut straight at the last line
          # at or before the left and the top edge (#line_at_or_before), which makes the corners the cuts
          # along every line before it would (#crossing_on_edge, ChainWalk), and the cutting stops at the
          # first line past the right or bottom edge (#past_edge?). The drawing area holds what is left to
          # the edges, so through a window the chip draws each pixel as on the whole screen.
          def each_cell(face, spans, edges, &block)
            return yield(face) if spans == Nodes::FillFace::PERSPECTIVE_NONE

            left_edge, top_edge, right_edge, bottom_edge = edges.map { |edge| Int32.mul(edge, 16) }
            across_shift, down_shift = cell_side_shifts(face, spans)
            left = face.map { |corner| corner[X] }.min
            top = face.map { |corner| corner[Y] }.min
            each_strip(face, Y, Int32.shift_left(1, down_shift + 4), top, spans, top_edge, bottom_edge) do |strip|
              each_cell_in_strip(strip, Int32.shift_left(1, across_shift + 4), left, spans, left_edge, right_edge, &block)
            end
          end

          # Whether a part lying between +line+ less +side+ and +line+ on one number lies past the edge
          # +high+ that way (in sixteenths), +line+ less +side+ at or past it, so draws nothing inside the
          # edges and is left out (#each_cell). The chip rounds a corner to the nearest pixel and draws a
          # pixel only where it lies strictly before a triangle's right or bottom side, so a part starting
          # at or past +high+ draws only at or past it, outside the drawing area.
          def past_edge?(line, side, high) = Int32.sub(line, side) >= high

          # The last line, +start+ and a multiple of +side+ on, at or before +low+ (in sixteenths): the line
          # a part is cut straight at. The parts before it end at or before +low+, so draw only before it,
          # outside the drawing area, as #past_edge? says of the other side.
          def line_at_or_before(low, start, side) = Int32.add(start, Int32.bit_and(Int32.sub(low, start), Int32.sub(0, side)))

          # +piece+ cut along every line of +number+ +start+ and a multiple of +side+ on, strictly inside
          # it, the part before each line in turn, then the rest. +start+ is at or before the piece's
          # least. A part of fewer than three corners is left out. So is everything before the edge
          # +low+: the piece is cut straight at the line at or before it, and the part before that line
          # left out; a piece lying wholly before it gives nothing. The cutting ends at the first line past
          # +high+ (#past_edge?).
          def each_strip(piece, number, side, start, spans, low, high)
            least, most = piece.map { |corner| corner[number] }.minmax
            line = first_line(least, start, side)
            rest = piece
            skip = line_at_or_before(low, start, side)
            if skip >= line
              return if skip >= most

              rest = cut(rest, number, skip, spans)[1]
              line = Int32.add(skip, side)
            end
            while line < most
              return if past_edge?(line, side, high)

              part, rest = cut(rest, number, line, spans)
              yield part if part.length >= 3
              line = Int32.add(line, side)
            end
            yield rest if rest.length >= 3 && !past_edge?(line, side, high)
          end

          # The first line, +start+ and a multiple of +side+ on, strictly past +least+.
          def first_line(least, start, side) = Int32.add(Int32.add(start, Int32.bit_and(Int32.sub(least, start), Int32.sub(0, side))), side)

          # The cells of one strip of a face (a part between two of its rows' lines), left to right: the
          # parts #each_strip cuts it into along the columns' lines, made without cutting.
          #
          # Why. A cut walks every corner of the piece it cuts and writes two new pieces, and cutting each
          # strip into cells that way, column by column, was most of what drawing a near wall cost. But a
          # strip is two runs of corners from its least x to its most, one each way round, x rising along
          # both (#strip_chains): its cell between two lines is the corners of each run between them and
          # the two places each run crosses the lines. So each run is walked once across the strip
          # (ChainWalk), each line's crossing made once, and each cell put together from them in the order
          # the strip's corners go round.
          #
          # A crossing is stepped (#corner_between) from the strip's corner at one end of the edge to the
          # one at its other, never from the last crossing on it, so it is the same whichever lines were
          # crossed before; a corner on the line is the crossing itself. So the pieces either side of a line
          # share their corners, and the strips above and below, whose edges these are too, make the same
          # ones.
          #
          # Each cell's left side is the two runs' last crossings, the run going back's first, and the
          # first cell's is the two runs' first corners: the strip's two corners at its least x, or its
          # one corner there twice (whose two triangles' first has no area, and is not sent). So every
          # cell of four corners is two crossings and the two made from them, which the runtime sends
          # without putting the cell together (Runtime::Faces#emit_four_corner_cell). A strip no line
          # crosses is one cell, sent as it is; one whose runs do not both rise (it is not flat, and
          # doubles back), or with more than two corners at its least, is cut as #each_strip cuts it.
          #
          # The cells before the edge +low+ (in sixteenths) are not made: the runs are walked straight to the
          # line at or before it, and their crossings there are the next cell's left side; a strip lying
          # wholly before it gives nothing. The walk stops at the first line past +high+ (#past_edge?), as
          # #each_strip's does.
          def each_cell_in_strip(strip, side, left, spans, low, high)
            least, most = strip.map { |corner| corner[X] }.minmax
            line = first_line(least, left, side)
            return yield(strip) unless line < most

            chains = strip_chains(strip)
            return each_strip(strip, X, side, left, spans, low, high) { |cell| yield cell } unless chains

            forward = ChainWalk.new(chains.forward)
            backward = ChainWalk.new(chains.backward)
            left_side = [chains.backward[0], chains.forward[0]]
            skip = line_at_or_before(low, left, side)
            if skip >= line
              return if skip >= most

              ahead_crossing = forward.cross(skip, spans)[1]
              left_side = [backward.cross(skip, spans)[1], ahead_crossing]
              line = Int32.add(skip, side)
            end
            while line < most
              return if past_edge?(line, side, high)

              ahead, ahead_crossing = forward.cross(line, spans)
              behind, behind_crossing = backward.cross(line, spans)
              cell = left_side + ahead + [ahead_crossing, behind_crossing] + behind.reverse
              yield cell.first(MOST_CORNERS) if cell.length >= 3
              left_side = [behind_crossing, ahead_crossing]
              line = Int32.add(line, side)
            end
            return if past_edge?(line, side, high)

            cell = left_side + forward.rest + chains.most_run + backward.rest.reverse
            yield cell.first(MOST_CORNERS) if cell.length >= 3
          end

          # A strip's corners from its least x to its most (#strip_chains): the run from the last corner at
          # its least on round to the first at its most (+forward+), the run from the first at its least the
          # other way round to the last at its most (+backward+), each taking in its two ends, and those at
          # its most in order round.
          StripChains = Data.define(:forward, :backward, :most_run)

          # The two runs of +strip+ from its least X to its most, or nil where x does not rise strictly
          # along both, or more than two corners are at its least (#each_cell_in_strip). Where two
          # corners share the least x (a strip whose left side is upright), the runs start at the two of
          # them; where several share the most, they end at the two ends of those. The corners at the least
          # are found from the first in the strip's order whose corner before is not at the least.
          def strip_chains(strip)
            xs = strip.map { |corner| corner[X] }
            least, most = xs.minmax
            return if least == most

            first_least = (0...xs.length).find { |at| xs[at] == least && xs[at - 1] != least }
            last_least = end_of_run(xs, first_least)
            return if run_between(strip, first_least, last_least).length > 2

            forward, first_most = rising_run(strip, xs, last_least, 1, most)
            backward, reached = rising_run(strip, xs, first_least, -1, most)
            return unless forward && backward

            last_most = end_of_run(xs, first_most)
            return unless reached == last_most

            StripChains.new(forward: forward, backward: backward, most_run: run_between(strip, first_most, last_most))
          end

          # Where the run of corners at the x of +xs+[+from+] ends, going on round from +from+.
          def end_of_run(xs, from)
            at = from
            at = (at + 1) % xs.length while xs[(at + 1) % xs.length] == xs[from] && (at + 1) % xs.length != from
            at
          end

          # The corners of +strip+ from +from+ round by +step+ (1 or -1) while x rises, to the first at
          # +most+, and where that one is in the strip; nil when x stops rising first.
          def rising_run(strip, xs, from, step, most)
            run = [strip[from]]
            at = from
            until xs[at] == most
              following = (at + step) % xs.length
              return unless xs[following] > xs[at]

              run << strip[following]
              at = following
            end
            [run, at]
          end

          # The corners of +strip+ from +from+ on round to +to+.
          def run_between(strip, from, to)
            run = [strip[from]]
            run << strip[from = (from + 1) % strip.length] until from == to
            run
          end

          # One run of a strip (StripChains) walked across it, a column's line at a time.
          class ChainWalk
            def initialize(corners)
              @corners = corners
              @at = 1 # The first corner not yet passed
            end

            # The corners passed before +line+, and the corner the run crosses it at: the one on it, or one
            # made on the edge reaching past it, stepped from the corner the run reached last, at the
            # edge's start, to the one at its end (FacePieces.corner_between).
            def cross(line, spans)
              passed = []
              while @corners[@at][X] < line
                passed << @corners[@at]
                @at += 1
              end
              finish = @corners[@at]
              if finish[X] == line
                @at += 1
                return [passed, finish]
              end

              from = @corners[@at - 1]
              [passed, FacePieces.corner_between(from, finish, Int32.sub(from[X], line), Int32.sub(finish[X], line), X, line, spans)]
            end

            # The corners not yet passed, short of the last, which is at the strip's most.
            def rest = @corners[@at...-1]
          end

          # +piece+ cut on the picture until each part's places run no more than PICTURE_REACH across and
          # down, and each part sent (see the module's note). The part past a cut waits while the part
          # before it is finished.
          def send_cut_on_picture(piece, width, height, levels, sent, bordered: false)
            waiting = [piece]
            until waiting.empty?
              part = waiting.pop
              while part.length >= 3
                number, line = find_picture_cut(part, width, height)
                unless number
                  send_fan(part, width, height, levels, sent, bordered: bordered)
                  break
                end

                part, past = cut(part, number, line, nil)
                waiting << past if waiting.length < MOST_WAITING
              end
            end
          end

          # Where +piece+ is cut on the picture, [TEXEL_U or TEXEL_V, the line], or nil when it need not be: across
          # first, at PICTURE_REACH past its least place moved down to a whole picture.
          def find_picture_cut(piece, width, height)
            [[TEXEL_U, width], [TEXEL_V, height]].each do |number, size|
              least, most = piece.map { |corner| corner[number] }.minmax
              base = Int32.bit_and(least, Int32.sub(0, size))
              return [number, Int32.add(base, PICTURE_REACH)] if Int32.sub(most, base) > PICTURE_REACH
            end
            nil
          end

          # +piece+ as a fan of triangles from its first corner, its places moved by whole pictures to
          # start between nought and the picture's size, each held to a byte. On a lit face (+levels+ not
          # nought) each corner carries its colour. A +bordered+ picture's places are not moved.
          def send_fan(piece, width, height, levels, sent, bordered: false)
            u_base = bordered ? 0 : Int32.bit_and(piece.map { |corner| corner[TEXEL_U] }.min, Int32.sub(0, width))
            v_base = bordered ? 0 : Int32.bit_and(piece.map { |corner| corner[TEXEL_V] }.min, Int32.sub(0, height))
            shaded = !levels.zero?
            sent_corners = piece.map do |corner|
              [Int32.shift_right(Int32.add(corner[X], 8), 4), Int32.shift_right(Int32.add(corner[Y], 8), 4),
               [Int32.sub(corner[TEXEL_U], u_base), 255].min, [Int32.sub(corner[TEXEL_V], v_base), 255].min,
               *(shaded ? [corner_color(corner[SHADE])] : [])]
            end
            (1...(sent_corners.length - 1)).each do |at|
              triangle = [sent_corners[0], sent_corners[at], sent_corners[at + 1]]
              sent << Triangle.new(corners: triangle, shaded: shaded) unless doubled_signed_area(triangle).zero?
            end
          end

          # The colour a corner of +shade+ (#corner_from_list) is sent with, the same for red, green and
          # blue: its whole part, held to FULL_COLOR.
          def corner_color(shade) = [Int32.shift_right(shade, 16), FULL_COLOR].min

          # The shade of a corner of light +light+ under a shading of +levels+ levels, nought of
          # them for a face not lit.
          def corner_shade(light, levels)
            return 0 if levels.zero?

            Int32.add(Int32.shift_left(light.clamp(0, Nodes::FillFace::LIGHTEST), 7), light_floor(levels))
          end

          # What the darkest light adds to a corner's colour, with sixteen bits of fraction, for a shading of
          # +levels+ levels: one level's worth of FULL_COLOR. The interpreter shows light 0 at the shading's
          # level nought, and a shading that darkens evenly makes level nought one level's worth bright, not
          # black; level n is n + 1 levels' worth. So the colour at a light is FULL_COLOR times the light and
          # one level more, which is the shading's brightness where each level starts, and the texel as it
          # is from the last level on.
          def light_floor(levels) = Int32.div(FULL_COLOR << 16, levels)

          # Twice the area of a triangle of corners [x, y, ...], signed.
          def doubled_signed_area(triangle)
            (a, b, c) = triangle
            Int32.sub(Int32.mul(Int32.sub(b[0], a[0]), Int32.sub(c[1], a[1])), Int32.mul(Int32.sub(c[0], a[0]), Int32.sub(b[1], a[1])))
          end
        end
      end
    end
  end
end
