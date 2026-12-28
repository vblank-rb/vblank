# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # A near face in perspective cut into equal pieces in its own space, worked out in Ruby:
        # the rules the maths chip's loop follows, number for number (PS1::Runtime::PlacePieces).
        # PlaceFaces mixes them in and draws a near face with no light by them; a lit one it cuts
        # into FacePieces' cells.
        #
        # ### Why a near face is cut
        #
        # The chip steps a picture straight across a triangle (psx-spx, "GPU Render Polygon
        # Commands"), so a face whose depth changes a lot for its size bends its picture. Cut into
        # pieces, each bends it less. Pieces equal in the face's own space fall on whole texels of
        # a picture whose sides are powers of two, and their corners are points the chip turns, so
        # cutting one costs no divide.
        #
        # ### How many pieces
        #
        # Each edge is cut into 1, 2, 4, 8 or 16 parts, its count from its own two points alone
        # (.side_count), and no face is cut finer than its own picture has texels (#face_caps): a
        # part narrower than a texel would have its corners rounded to the texel before. An edge two
        # faces share is cut as finely as the finer of them asks, so both count it alike. A face of
        # one plain colour, a picture of one texel, has no texel a cut could put wrong, so it is cut
        # only as far as a face beside it asks. A face takes, each way, the
        # largest of the counts of its two edges running that way and of its own
        # (.counted_parts): an edge can lie off the screen where it comes near, above the top of it
        # say, while the face's middle is seen there, so the face is counted at the nearest any of
        # it can be on the screen, as its edges are.
        #
        # A picture stepped straight across a part +length+ / n long, whose depth changes by
        # +change+ / n at +depth+ ahead, lands furthest off at its middle, by about
        # length * change / (4 n² depth²) of the face's own space, which the focal length over the
        # depth puts on the screen. So n is the least count with n² depth² at least the change of
        # depth times the edge's weight, the weight being its length times the focal length over
        # four times the pixels allowed (.edge_measure). The depth is the nearer end's, held to the
        # near limit and to how near the edge can be while it is on the screen (.nearest_to_side).
        #
        # An edge is also counted as if it got at least a quarter of its length deeper, however
        # little it does: a wall's upright edges get no deeper at all, yet must be cut where they
        # are near, or the parts beside them are long slivers fanning out from one corner, and the
        # picture bends along them. It is the same as holding each part of a near edge to a few
        # dozen pixels on the screen. Both numbers are worked out when the program is built.
        #
        # ### A lit face of one plain colour
        #
        # It has no picture to bend, only its light, so it is cut too, but an edge is allowed
        # PLAIN_ALLOWANCE_FACTOR times as far off where no face on it has a picture
        # (.edge_allowed). The light changes smoothly, so a shift in it shows far less than one in
        # a picture's lines.
        #
        # ### How near it comes
        #
        # The rule keeps a straight line of a picture within three pixels of where it belongs, two
        # on a line that works its picture out at every pixel (#allowed_quarter_pixels), until
        # a face is so near that a piece is down to one texel of its picture: its corners can name
        # only whole texels, and a texel is then dozens of pixels. A piece crossing the near limit
        # has its cut corners rounded to whole texels, with the same effect.
        #
        # On an edge with a smaller count than its face takes, each point is moved back to the
        # nearest of the edge's own points (.side_point), so the outer pieces close onto the edge
        # as its other face cuts it.
        #
        # ### The points
        #
        # Point j of n between two corners is (a (n - j) + b j) / n, each number rounded down
        # (.point_between): the same from either end, and every other point of a count of 2 n.
        #
        # ### What is left out before it is turned
        #
        # A face is flat, so how far a point of it is past one side of the window (or behind the
        # near limit) goes up or down evenly along a row of points and down a column (.sides_of). So
        # each row of pieces is told, from how far past each side its two ends are, which of its
        # columns can show (.shown_row), and only those points need turning. Only a piece that
        # paints nothing is left out: a side is passed by some pixels to spare, and by more than
        # rounding can move a point from where the face's corners say it is.
        #
        # ### What is sent
        #
        # Each piece, row by row from the face's first corner, as a quadrangle given to the chip in
        # the order 1, 0, 2, 3, as a whole face is. A piece wholly behind the near limit, or whole
        # and wholly past one side of the window, is left out. A piece crossing the near limit, or
        # with a corner outside the box or past what the chip can turn, is cut and clipped by the
        # processor and sent as triangles (FacePieces), told front or back by itself. A face with
        # no marked corner is told front or back once, as a whole; one with a marked corner,
        # piece by piece.
        #
        # ### A lit piece is often drawn flat
        #
        # A lit piece whose corners' greys are within MOST_FLAT_GREY_SPREAD of each other is sent
        # flat, in the middle of them, in place of shaded. By the emulator's figures (Beetle PSX,
        # gpu_polygon.c; psx-spx gives none), the chip takes longer to set up a shaded textured
        # triangle than a flat one, and a piece is two triangles.
        #
        # The picture shows no wider step for it. On the brightest texel, one step of what the
        # screen shows is 128/31 of the chip's greys. Two pieces side by side share the corners on
        # their edge, and each is within half the spread of them, so they differ by no more than the
        # spread: a step at most, as neighbouring pixels of a shaded wall do. A shaded piece beside
        # a flat one differs by half that.
        module NearPieces
          # How many times as far off an edge is allowed to be where every face on it shows one
          # plain colour: with no picture to bend, only its light is off, which is smooth and shows
          # far less.
          PLAIN_ALLOWANCE_FACTOR = 2

          # A lit piece whose greys differ by no more than this is drawn flat: a step of what the
          # screen shows on the brightest texel.
          MOST_FLAT_GREY_SPREAD = 4

          # The quarter pixels the rule of the counts allows a picture to be off. It is under the
          # distance a line ends up from its place, since the chip also puts each corner on a whole
          # pixel. A line that works its picture out at every pixel (`perspective: :every_pixel`)
          # is allowed less, which cuts more pieces. A place takes the finest any of its lines asks,
          # so faces two of them draw are counted alike along the edge they share.
          ALLOWED_QUARTER_PIXELS = 5
          EVERY_PIXEL_ALLOWED_QUARTER_PIXELS = 3

          # An edge is counted as if it got at least one in this many of its length deeper.
          LENGTH_SHARE_COUNTED_DEEPER = 4

          # How far a point of a piece can be, along one of the viewer's arrows, from where the
          # face's corners as turned put it: its point in the shape is rounded down, and so is each
          # turning. It is under ten, and this is the power of two over that, which the loop's
          # shifts need. A smaller one paints nothing wrong in the views the tests try, but it is
          # the bound that keeps every point inside, which no set of views can show.
          TURNING_SLACK = 16

          # How many pixels past a side of the window a point must be to count as past it. The chip
          # puts a point on the nearest pixel, and its divide can be off, by more for a point far
          # to the side (psx-spx, "GTE Division Inaccuracy"). Less paints nothing wrong in the
          # views the tests try; the margin is kept for the corner they do not reach, and costs
          # only a piece drawn that could have been left out.
          SIDE_MARGIN_PIXELS = 4

          # A side's numbers are held to this many fewer bits, so a row's sum with them is one word.
          SIDE_SHIFT = 5

          # A face with a corner this far from the viewer along any arrow, or farther, is not looked
          # at for pieces to leave out: its numbers would not fit a word.
          MOST_TURNED_OFFSET = 1 << 19

          # The same for a chip's projection distance this long, or longer.
          MOST_DROPPING_DISTANCE = 1 << 11

          # A face's edges by their two corners: top, right, bottom and left, as its corners go
          # round.
          EDGES = Ractor.make_shareable([[0, 1], [1, 2], [3, 2], [0, 3]])

          # The counts short of the finest a side is cut into, and the finest.
          COARSE_COUNTS = [1, 2, 4, 8].freeze
          FINEST_COUNT = 16

          # A depth and a change of depth are held to the most the chip's depth holds, so a depth
          # squared is a word.
          MOST_COUNTED_DEPTH = 0xFFFF

          # The fraction bits of a screen ratio (.screen_ratio).
          SCREEN_RATIO_BITS = 16

          # The most parts a face is cut into: +face+ for its own count each way, by its own
          # picture, and +edges+ for its four sides', each by the finest face on that edge. +plain+
          # is whether it can only show pictures of one texel, and +plain_edges+ whether every face
          # on each side can.
          Caps = Data.define(:face, :edges, :plain_edges, :plain) do
            # As the cartridge reads them: a power of two in three bits each, the face's first.
            def packed = [face, *edges].each_with_index.sum { |most, k| (most.bit_length - 1) << (3 * k) }
          end

          # One piece of a face: the triangles the chip is sent for it, none for a piece left out,
          # and +slow+ for one the processor cuts.
          Piece = Data.define(:triangles, :slow)

          # What an edge's count is worked out from besides where the chip turns its ends to: its
          # weight, and the least change of depth it is counted as having. Both are the edge's own,
          # whatever the view (.edge_measure).
          Edge = Data.define(:weight, :least_change)

          # A piece's corner before the chip turns it: its point in the shape's own space, packed
          # as the chip takes it, its texel on the picture and its light.
          Corner = Data.define(:vector, :u, :v, :light)

          module_function

          # The quarter pixels allowed for a line whose picture is worked out +spans+ pixels apart.
          def allowed_quarter_pixels(spans)
            spans == 1 ? EVERY_PIXEL_ALLOWED_QUARTER_PIXELS : ALLOWED_QUARTER_PIXELS
          end

          # The quarter pixels an edge is allowed, +allowed+ being a picture's and +plain+ whether
          # no face on the edge has one.
          def edge_allowed(allowed, plain) = plain ? allowed * PLAIN_ALLOWANCE_FACTOR : allowed

          # The Edge from +from+ to +to+, two packed points, under +focal+ (in sixteenths of a
          # pixel) with +allowed+ quarter pixels: its length times the focal length over four times
          # the pixels allowed, and the share of its length it is counted as getting deeper, the
          # length and each result rounded up.
          def edge_measure(from, to, focal:, allowed:)
            squared = from.zip(to).sum { |a, b| (a - b) * (a - b) }
            length = Integer.sqrt(squared)
            length += 1 if length * length < squared
            over = PlaceDrawing::SUBPIXEL * allowed
            Edge.new(weight: ((length * focal) + over - 1) / over,
                     least_change: (length + LENGTH_SHARE_COUNTED_DEEPER - 1) / LENGTH_SHARE_COUNTED_DEEPER)
          end

          # The least depth from which no edge of a face with the corners +corners+ (packed points)
          # and the caps +caps+ is cut, under +focal+ with +allowed+ quarter pixels: a face that far
          # ahead is one piece, and so is every edge it shares with a face beside it, which is
          # counted no nearer (.side_count).
          # An edge's depth changes by no more than its length and the turning's rounding. Nought
          # where no edge of the face is cut.
          def uncut_depth(corners, caps, focal:, allowed:)
            depths = EDGES.zip(caps.edges, caps.plain_edges).filter_map do |(a, b), most, plain|
              next if most == 1

              from, to = corners.values_at(a, b)
              edge = edge_measure(from, to, focal: focal, allowed: edge_allowed(allowed, plain))
              squared = from.zip(to).sum { |one, other| (one - other) * (one - other) }
              change = [Integer.sqrt(squared) + TURNING_SLACK, edge.least_change].max
              Integer.sqrt(change.clamp(0, MOST_COUNTED_DEPTH) * edge.weight) + 1
            end
            depths.max || 0
          end

          # What a point's distance to the side is multiplied by to give the depth at which it
          # comes on to the screen: the chip's projection distance over the pixels from the middle
          # to the screen's farther edge, with SCREEN_RATIO_BITS of fraction. +middle+ is in
          # sixteenths of a pixel and +size+ the screen's in pixels.
          def screen_ratio(distance, middle, size)
            reach = [middle, (size * PlaceDrawing::SUBPIXEL) - middle].max
            (distance * PlaceDrawing::SUBPIXEL << SCREEN_RATIO_BITS) / reach
          end

          # How many parts the edge from +from+ to +to+ (PlaceFaces::KeptPoint) is cut into, with
          # its +edge+ (Edge), the screen's +ratios+ across and down, and +near+, the near limit as
          # a depth. One for an edge wholly behind the near limit.
          def side_count(from, to, edge, ratios, near, most)
            return 1 if from.behind? && to.behind?

            counted_parts(counted_depth([from, to], ratios, near), (from.turned[2] - to.turned[2]).abs, edge, most)
          end

          # The most parts a face showing +picture+ is cut into: no more than the texels it has
          # across or down, a power of two.
          def finest_count(picture)
            texels = [picture.width, picture.height].min
            [FINEST_COUNT, 1 << (texels.bit_length - 1)].min
          end

          # The depth something with the points +corners+ (PlaceFaces::KeptPoint) is counted at:
          # its nearest corner's, held to +near+ and to how near it can be while it is on the
          # screen, across and down (.nearest_to_side).
          def counted_depth(corners, ratios, near)
            turned = corners.map(&:turned)
            to_side = ratios.each_with_index.map do |ratio, axis|
              nearest_to_side(turned.map { |point| point[axis] }, ratio)
            end
            [turned.map { |point| point[2] }.min, near, *to_side].max.clamp(0, MOST_COUNTED_DEPTH)
          end

          # The least count of parts for +edge+ (Edge), whose depth changes by +change+, seen at
          # +depth+, and no more than +most+.
          def counted_parts(depth, change, edge, most)
            counted = [change, edge.least_change].max.clamp(0, MOST_COUNTED_DEPTH)
            count = COARSE_COUNTS.find { |coarse| coarse * coarse * depth * depth >= counted * edge.weight }
            [count || FINEST_COUNT, most].min
          end

          # The nearest something whose points lie +distances+ to the same side of the viewer can
          # be while it is on the screen; nought where they lie either side.
          def nearest_to_side(distances, ratio)
            return 0 unless distances.all?(&:positive?) || distances.all?(&:negative?)

            (distances.map(&:abs).min * ratio) >> SCREEN_RATIO_BITS
          end

          # Point +at+ of +count+ (a power of two) from +from+ to +to+, lists of numbers alike:
          # each rounded down.
          def point_between(from, to, at, count)
            shift = count.bit_length - 1
            from.zip(to).map { |a, b| ((a * (count - at)) + (b * at)) >> shift }
          end

          # Point +at+ of +count+ along a side whose own count is +own+: moved back to the nearest
          # of its own points.
          def side_point(from, to, at, count, own) = point_between(from, to, at - (at % (count / own)), count)

          # The points of a face with +corners+, a list of numbers each, its edges counted +counts+
          # (top, right, bottom and left, as its corners go round) and cut into +columns+ by +rows+
          # pieces: a row of points for each row of pieces and one more, each row from the left
          # side to the right.
          def grid(corners, counts, columns, rows)
            top, right, bottom, left = counts
            (0..rows).map do |row|
              ends = [point_between(corners[0], corners[3], row, rows), point_between(corners[1], corners[2], row, rows)]
              (0..columns).map do |column|
                if row.zero? then side_point(corners[0], corners[1], column, columns, top)
                elsif row == rows then side_point(corners[3], corners[2], column, columns, bottom)
                elsif column.zero? then side_point(corners[0], corners[3], row, rows, left)
                elsif column == columns then side_point(corners[1], corners[2], row, rows, right)
                else point_between(*ends, column, columns)
                end
              end
            end
          end

          # One side a piece can be wholly past: a point is past it by +values+ (one for each of the
          # face's corners) where that is more than +threshold+.
          Side = Data.define(:values, :threshold)

          # The four sides of +window+ and the near limit, for a face with +corners+
          # (PlaceFaces::KeptPoint): +distance+ is the chip's projection distance, +middle+ the
          # screen's middle in sixteenths of a pixel and +near+ the near limit as a depth. None
          # where a corner is too far to work them out, or the projection distance too long.
          def sides_of(corners, window:, distance:, middle:, near:)
            turned = corners.map(&:turned)
            held = turned.flatten.all? { |part| part >= -MOST_TURNED_OFFSET && part < MOST_TURNED_OFFSET }
            return [] unless held && distance < MOST_DROPPING_DISTANCE

            left, top, right, bottom = window
            across, down = middle.map { |at| at / PlaceDrawing::SUBPIXEL }
            behind = Side.new(values: turned.map { |point| near - point[2] }, threshold: TURNING_SLACK)
            [[0, 1, right - across], [0, -1, across - left], [1, 1, bottom - down], [1, -1, down - top]]
              .map do |axis, sign, pixels|
                reach = pixels + SIDE_MARGIN_PIXELS
                values = turned.map { |point| ((sign * distance * point[axis]) - (reach * point[2])) >> SIDE_SHIFT }
                Side.new(values: values, threshold: (((distance + reach.abs) * TURNING_SLACK) >> SIDE_SHIFT) + 1)
              end << behind
          end

          # The columns of row +row+ of pieces that can show, as the first and the one past the last
          # (none where the first is not below it), for a face with sides +sides+ (.sides_of), its
          # edges counted +counts+ and cut into +columns+ by +rows+ pieces.
          #
          # A side's number at the row's two ends is taken as low as any point of the row's left and
          # right ends can have it, so every point is at least as far past the side as the line
          # between the two says. Along the top and bottom edges a point can be moved back to an
          # edge's own point, +lag+ columns before its own.
          def shown_row(sides, counts, row, columns, rows)
            top, right, bottom, left = counts
            lag = [row.zero? ? (columns / top) - 1 : 0, row == rows - 1 ? (columns / bottom) - 1 : 0].max
            sides.reduce([0, columns]) do |(first, past), side|
              v0, v1, v2, v3 = side.values
              near_end = [row - (row % (rows / left)), row + 1].map { |at| number_between(v0, v3, at, rows) }.min
              far_end = [row - (row % (rows / right)), row + 1].map { |at| number_between(v1, v2, at, rows) }.min
              limit = side.threshold
              if near_end > limit && far_end > limit then [first, 0]
              elsif far_end > limit
                [first, [past, (((limit - near_end) * columns) / (far_end - near_end)) + 1 + lag].min]
              elsif near_end > limit
                from = -((-(near_end - limit) * columns) / (near_end - far_end))
                [[first, from - 1].max, past]
              else [first, past]
              end
            end
          end

          # Number +at+ of +count+ (a power of two) from +from+ to +to+, rounded down.
          def number_between(from, to, at, count) = point_between([from], [to], at, count).first

          public

          # ### The most parts each face is cut into

          # The Caps of every face of +faces+ on +line+, in order: +points+ its points and +sizes+
          # its pictures, in their order. Two edges are one where their two ends are at the same
          # places.
          def face_caps(line, faces:, points:, sizes:)
            read = (0...(faces.length / PlaceDrawing::FACE_STRIDE)).map { |number| PlaceFaces::Face.read(faces, number) }
            held = read.map { |face| pictures_held(line, face, sizes) }
            own = held.map { |pictures| pictures.map { |picture| NearPieces.finest_count(picture) }.max }
            # A lit face of one texel still has colours a cut can put right.
            own = own.map { |most| cut_rule(line).lit && most == 1 ? FINEST_COUNT : most }
            ends = read.map { |face| edge_ends(face, points) }
            on_edge = ends.zip(own).each_with_object({}) do |(edges, most), found|
              edges.each { |edge| found[edge] = [found.fetch(edge, 1), most].max }
            end
            plain = held.map { |pictures| pictures.all? { |picture| picture.width == 1 && picture.height == 1 } }
            pictured = ends.zip(plain).reject(&:last).flat_map(&:first).to_set
            read.each_index.map do |number|
              Caps.new(face: own[number], edges: ends[number].map { |edge| on_edge.fetch(edge) },
                       plain_edges: ends[number].map { |edge| !pictured.include?(edge) }, plain: plain[number])
            end
          end

          # The same of the faces +request+ draws.
          def caps_of(request)
            face_caps(request.line, faces: request.faces, points: request.points,
                                    sizes: request.pictures.map(&:first))
          end

          # ### A face's pieces

          # The triangles the chip is sent for +face+ cut into its pieces, in order. The pieces the
          # processor cuts come after the others: a face is flat, so its pieces do not overlap and
          # the picture is the same, and the loop reaches them with nothing else of the face's
          # pieces left to do.
          def piece_triangles(request, face, turned, caps)
            cut, quads = face_in_pieces(request, face, turned, caps).partition(&:slow)
            (quads + cut).flat_map(&:triangles)
          end

          # The pieces (Piece) face +number+ of +request+ is sent as, or nil for one not cut into
          # equal pieces: sent whole, or seen with no perspective.
          def pieces(request, number, dropping: true)
            turned = turn_points(request, viewer_in_shape(request))
            face = PlaceFaces::Face.read(request.faces, number)
            caps = caps_of(request)[number]
            face_in_pieces(request, face, turned, caps, dropping: dropping) if cut_in_pieces?(request, face, turned, caps)
          end

          # The columns of each row of pieces of face +number+ of +request+ that can show
          # (.shown_row), or nil for a face not cut into equal pieces.
          def shown_columns(request, number)
            turned = turn_points(request, viewer_in_shape(request))
            face = PlaceFaces::Face.read(request.faces, number)
            caps = caps_of(request)[number]
            return unless cut_in_pieces?(request, face, turned, caps)

            shown_rows(request, face, turned, *counts_of(request, face, turned, caps))
          end

          # The count of each side of face +number+ of +request+: top, right, bottom and left.
          def side_counts(request, number)
            turned = turn_points(request, viewer_in_shape(request))
            counts_of(request, PlaceFaces::Face.read(request.faces, number), turned, caps_of(request)[number]).first
          end

          # The columns and rows of pieces face +number+ of +request+ is cut into.
          def piece_counts(request, number)
            turned = turn_points(request, viewer_in_shape(request))
            counts_of(request, PlaceFaces::Face.read(request.faces, number), turned, caps_of(request)[number]).last
          end

          # The points face +number+ of +request+ is cut at, a row of packed points each.
          def piece_points(request, number)
            turned = turn_points(request, viewer_in_shape(request))
            face = PlaceFaces::Face.read(request.faces, number)
            grid_of(request, face, turned, caps_of(request)[number]).map { |row| row.map(&:vector) }
          end

          private

          # The pictures +face+ can show of +sizes+: every one where the game changes its slot,
          # which it can point at any of them, and its own otherwise. Where the place's pictures
          # are all of one size the two answer alike. Where they are not, the face goes the slower
          # way (PlaceFaces#always_clipped?), and this decides only how finely a face beside it
          # cuts the edge they share, so no picture on the screen is known to tell them apart.
          def pictures_held(line, face, sizes)
            changed = @changed_slots.fetch(PlaceDrawing.name_of(line.place, :slots), [])
            changed.include?(face.slot) || changed.include?(false) ? sizes : [sizes.fetch(face.slot)]
          end

          # Each edge of +face+ by where its two ends are, the lesser first.
          def edge_ends(face, points)
            EDGES.map do |ends|
              ends.map { |k| points[face.corners[k].first * PlaceDrawing::POINT_STRIDE, PlaceDrawing::POINT_STRIDE] }.sort
            end
          end

          def cut_in_pieces?(request, face, turned, caps)
            return false if request.view.perspective == Nodes::FillFace::PERSPECTIVE_NONE

            picture = shape_of(request.pictures[picture_number(request, face)].first)
            !sent_as_one?(request, face, picture, turned, caps) && !always_clipped?(request.line, face, picture)
          end

          # The count of each edge of +face+ (top, right, bottom and left), and the columns and
          # rows of pieces it is cut into.
          def counts_of(request, face, turned, caps)
            view = request.view
            corners = face.points.map { |point| turned.points[point] }
            vectors = face.points.map { |point| turned.vectors[point] }
            distance = PlaceFaces.projection_distance(view.focal)
            ratios = [[view.middle_x, FacePieces::SCREEN_WIDTH], [view.middle_y, FacePieces::SCREEN_HEIGHT]]
                       .map { |middle, size| NearPieces.screen_ratio(distance, middle, size) }
            near = PlaceFaces.near_depth(view.near, turned.bits)
            face_depth = NearPieces.counted_depth(corners, ratios, near)
            sides, own = EDGES.zip(caps.edges, caps.plain_edges).map do |(a, b), most, plain|
              from, to = corners.values_at(a, b)
              allowed = NearPieces.edge_allowed(cut_rule(request.line).allowed, plain)
              edge = NearPieces.edge_measure(vectors[a], vectors[b], focal: view.focal, allowed: allowed)
              change = (from.turned[2] - to.turned[2]).abs
              [NearPieces.side_count(from, to, edge, ratios, near, most),
               NearPieces.counted_parts(face_depth, change, edge, caps.face)]
            end.transpose
            [sides, [0, 1].map { |way| (sides.values_at(way, way + 2) + own.values_at(way, way + 2)).max }]
          end

          # The grid of +face+ (.grid) as Corners.
          def grid_of(request, face, turned, caps)
            picture = shape_of(request.pictures[picture_number(request, face)].first)
            lights = levels_of(request).zero? ? [0, 0, 0, 0] : PlaceFaces.corner_lights(face, request.point_lights)
            corners = face.points.zip(texels(face, picture), lights).map do |point, (u, v), light|
              [*turned.vectors[point], u, v, light]
            end
            sides, (columns, rows) = counts_of(request, face, turned, caps)
            NearPieces.grid(corners, sides, columns, rows).map do |row|
              row.map { |x, y, z, u, v, light| Corner.new(vector: [x, y, z], u: u, v: v, light: light) }
            end
          end

          def shown_rows(request, face, turned, counts, (columns, rows))
            view = request.view
            sides = NearPieces.sides_of(face.points.map { |point| turned.points[point] },
                                        window: request.clip,
                                        distance: PlaceFaces.projection_distance(view.focal),
                                        middle: [view.middle_x, view.middle_y],
                                        near: PlaceFaces.near_depth(view.near, turned.bits))
            (0...rows).map { |row| NearPieces.shown_row(sides, counts, row, columns, rows) }
          end

          def face_in_pieces(request, face, turned, caps, dropping: true)
            corners = face.points.map { |point| turned.points[point] }
            return [] if corners.all?(&:behind?)

            marked = corners.any?(&:mark)
            return [] if dropping && !marked && far_past_window?(corners, request.clip)
            return [] unless marked || front?(request.view, corners)

            grid = grid_of(request, face, turned, caps)
            chip = configured_gte(request.view, viewer_in_shape(request), PlaceFaces.middle_of(request.points),
                                  turned.bits)
            near = PlaceFaces.near_depth(request.view.near, turned.bits)
            kept = grid.map { |row| row.map { |corner| turn_point(chip, corner.vector, near) } }
            number = picture_number(request, face)
            shown = shown_rows(request, face, turned, *counts_of(request, face, turned, caps)) if dropping
            (0...(grid.length - 1)).flat_map do |row|
              (0...(grid[row].length - 1)).map do |column|
                next Piece.new(triangles: [], slow: false) if shown && !column.between?(shown[row][0], shown[row][1] - 1)

                around = [[row, column], [row, column + 1], [row + 1, column + 1], [row + 1, column]]
                send_piece(request, number, around.map { |i, j| grid[i][j] }, around.map { |i, j| kept[i][j] },
                           marked: marked, bits: turned.bits)
              end
            end
          end

          # The piece of picture +number+ with +corners+ (Corner) turned to +points+, in the order
          # the face's corners go round. +marked+ is whether a corner of the whole face has a mark.
          def send_piece(request, number, corners, points, marked:, bits:)
            left_out = Piece.new(triangles: [], slow: false)
            return left_out if points.all?(&:behind?)

            if points.none?(&:mark)
              return left_out if past_window?(points, request.clip)

              if points.all? { |point| drawable_by_chip?(point) }
                return left_out unless !marked || front?(request.view, points)

                return Piece.new(triangles: piece_quad(request, number, corners, points), slow: false)
              end
            end
            Piece.new(triangles: cut_piece(request, number, corners, points, bits: bits), slow: true)
          end

          # Does a face with unmarked +points+ lie wholly past one side of +clip+ by more than the
          # rounding of its pieces' points, so that no piece of it draws anything?
          def far_past_window?(points, clip)
            left, top, right, bottom = clip
            margin = SIDE_MARGIN_PIXELS
            past_window?(points, [left - margin, top - margin, right + margin, bottom + margin])
          end

          # Does a piece with unmarked +points+ lie wholly past one side of +clip+, so that it draws
          # nothing? The chip draws from a shape's left edge up to its right one, and from its top
          # down to its bottom, the far one of each left out.
          def past_window?(points, clip)
            left, top, right, bottom = clip
            across, down = points.map { |point| [point.x, point.y] }.transpose
            across.max <= left || across.min >= right || down.max <= top || down.min >= bottom
          end

          def piece_quad(request, number, corners, points)
            sent = points.zip(corners).map { |point, corner| [point.x, point.y, corner.u, corner.v] }
            levels = levels_of(request)
            unless levels.zero?
              greys = corners.map { |corner| FacePieces.corner_color(FacePieces.corner_shade(corner.light, levels)) }
              sent = sent.zip(piece_greys(greys)).map { |corner, grey| [*corner, grey] }
            end
            c0, c1, c2, c3 = sent
            [PlaceFaces::SentTriangle.new(picture: number, corners: [c1, c0, c2]), PlaceFaces::SentTriangle.new(picture: number, corners: [c0, c2, c3])]
          end

          # The greys a piece whose corners have +greys+ is sent with: the middle of them at every
          # corner where they are within MOST_FLAT_GREY_SPREAD, their own where not.
          def piece_greys(greys)
            least, most = greys.minmax
            most - least > MOST_FLAT_GREY_SPREAD ? greys : [(least + most) >> 1] * greys.length
          end

          # A piece the processor cuts at the near limit and clips to the box, as a face with no
          # perspective is (FacePieces). It is shaded: each corner it is cut to has its own light.
          def cut_piece(request, number, corners, points, bits:)
            view = request.view
            held = corners.map { |corner| [corner.u << 16, corner.v << 16, corner.light] }
            list = if points.none?(&:mark)
                     points.zip(held).map { |point, (u, v, light)| [point.x * 16, point.y * 16, u, v, 0, light] }
                   else
                     cut_at_near(view, points, held, bits)
                   end
            return [] if list.length < 3
            return [] if view.both_sides != 1 && !polygon_area(list).positive?

            picture = request.pictures[number].first
            FacePieces.triangles(corners: list, edges: request.clip, spans: Nodes::FillFace::PERSPECTIVE_NONE,
                                 width: picture.width, height: picture.height, levels: levels_of(request),
                                 box: PlaceFaces::BOX)
                      .map { |triangle| PlaceFaces::SentTriangle.new(picture: number, corners: triangle.corners) }
          end
        end
      end
    end
  end
end
