# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # The rules the PlayStation draws a place's faces by when its maths chip turns the corners,
        # worked out in Ruby: what the program's own face loop does in MIPS, number for number. The
        # program's build reads the faces' records from here, and its checked run has the
        # interpreter draw places with it (Reference#draw_places_with), so the two are held to the
        # same pixels.
        #
        # ### A drawing
        #
        # Every point of the shape is turned once, by the chip's RTPS, and kept: the pixel it lands
        # on and how far ahead it is, or a mark. A point nearer than the near limit is marked
        # BEHIND. A point the chip could not work out, past the 1023 pixels it holds either way or
        # past the depth it holds, is marked LIMITED (its FLAG register says so).
        #
        # A face whose four corners have no mark and lie in the BOX is sent to the graphics chip as
        # one quadrangle from its own corners, its picture's places read from its record. The chip
        # draws a quadrangle as two triangles, its first three corners and its last three (psx-spx,
        # "GPU Render Polygon Commands"), so the corners are given in the order 1, 0, 2, 3 to make
        # the triangles the face's halves either side of the diagonal from corner 0 to corner 2.
        #
        # Any other face goes the slower way: cut at the near limit, its marked corners worked out
        # by the processor, then clipped to the BOX and sent as triangles (PS1::FacePieces).
        #
        # ### Why two faces sharing an edge meet
        #
        # A point is kept once, so both faces read the same answer for it. Where both ends of the
        # edge have no mark and are in the box, both faces send the chip those two corners: a face
        # clipped to the box never cuts an edge inside it. Where an end is marked or outside, both
        # faces go the slower way and cut the edge by the same sums, the cut at the near limit
        # always worked out from the end in front to the end behind.
        #
        # ### Which way a face is turned
        #
        # Told by the area its corners go round on the screen: seen from in front where that goes
        # clockwise, the rule the other consoles fill by. It is the cross product of the face's two
        # diagonals, or the areas of its two halves added, never one half's alone: a face with a
        # corner in the middle of a side has a half that is only that side, which rounding turns
        # either way, and a face that is not flat can have one half turned to the viewer and the
        # rest away. The chip's NCLIP gives the area of one triangle, so the loop asks it for
        # the triangle of corner 0, corner 2 and the point as far from corner 0 as corner 3 is
        # from corner 1.
        #
        # ### A face that is not flat
        #
        # A game can give a face four corners that do not lie in one plane. The chip draws it as
        # its two halves, each flat, either side of the diagonal from corner 0 to corner 2, as it
        # draws any quadrangle (psx-spx, "GPU Render Polygon Commands"). The other consoles fill
        # the four corners as one polygon.
        class PlaceFaces
          # The most a triangle's corners may be apart, across and down, for the chip to draw it
          # (psx-spx, "GPU Render Polygon Commands").
          MOST_TRIANGLE_WIDTH = 1023
          MOST_TRIANGLE_HEIGHT = 511

          # The screen widened to the most the chip draws across, the same each side:
          # [left, top, right, bottom] in pixels, each a line a corner may lie on.
          BOX_LEFT = -((MOST_TRIANGLE_WIDTH - Console::PLAYSTATION.screen_size[0] + 1) / 2)
          BOX_TOP = -((MOST_TRIANGLE_HEIGHT - Console::PLAYSTATION.screen_size[1] + 1) / 2)
          BOX = [BOX_LEFT, BOX_TOP, BOX_LEFT + MOST_TRIANGLE_WIDTH, BOX_TOP + MOST_TRIANGLE_HEIGHT].freeze

          # A kept point is two words, and a record names a corner's by how many bytes into the kept
          # points it is, in sixteen bits. The first is kept for no point: a face that names it goes
          # the slower way.
          KEPT_POINT_BYTES = 8
          MOST_POINTS = ((1 << 16) / KEPT_POINT_BYTES) - 2

          # The fraction bits a shape's points are packed with, measured from its middle in signed
          # sixteen bits. The preferred count is taken where the shape and the near limit allow it:
          # fewer for a bigger shape, and more for a near limit so close that the chip would
          # overflow on a point just in front of it.
          PREFERRED_BITS = 10
          MOST_BITS = 12

          # A record's command: a quadrangle, opaque, with a picture shown as it is (psx-spx, "GPU
          # Render Polygon Commands").
          RECORD_COMMAND = 0x2D00_0000

          # One triangle the chip is sent: the number of its picture among the place's, and three
          # corners [x, y, u, v] (pixels and the picture's texels).
          SentTriangle = Data.define(:picture, :corners)

          # A point as a drawing keeps it: +mark+ nil, :behind or :limited; +x+ and +y+ the pixel it
          # lands on (read only where there is no mark); +depth+ how far ahead, as the chip's SZ;
          # and +turned+, the chip's MAC1 to MAC3, across, down and ahead.
          KeptPoint = Data.define(:mark, :x, :y, :depth, :turned) do
            def behind? = mark == :behind
          end

          # What a record holds of a picture: its size, its texture window, and its colour table and
          # page as a triangle's corners carry them (the high halves of their words).
          Picture = Data.define(:width, :height, :window, :table, :page)

          # Where a place's faces table keeps a face's corners: [point, u, v] for each of the four,
          # after its slot.
          Face = Data.define(:slot, :corners) do
            def self.read(faces, number)
              at = number * PlaceDrawing::FACE_STRIDE
              corners = Array.new(PlaceDrawing::CORNERS) { |k| faces[at + 1 + (k * PlaceDrawing::CORNER_FIELDS), 3] }
              new(slot: faces[at + PlaceDrawing::FACE_SLOT], corners: corners)
            end

            def points = corners.map(&:first)
          end

          # The fraction bits to pack +points+ (three numbers each) with for a drawing with the near
          # limit +near+ and the focal length +focal+ (PlaceDrawing::View's), or nil where no number
          # of them serves: the shape too big for sixteen bits, or the near limit so small that a
          # point just in front of it would overflow the chip's divide (psx-spx, "GTE Division
          # Inaccuracy").
          def self.point_bits(points, near:, focal:)
            middle = middle_of(points)
            extent = points.each_slice(3).flat_map { |point| point.zip(middle).map { |at, mid| (at - mid).abs } }.max
            fitting = MOST_BITS.downto(0).find { |bits| rounded(extent, bits) <= 0x7FFF }
            needed = fewest_bits(near: near, focal: focal)
            return unless fitting && needed && needed <= fitting

            [fitting, [needed, PREFERRED_BITS].max].min
          end

          # The fewest fraction bits at which the chip can divide for every point in front of the
          # near limit +near+, seen with the focal length +focal+, or nil where none serves.
          def self.fewest_bits(near:, focal:)
            distance = projection_distance(focal)
            (0..MOST_BITS).find { |bits| near_depth(near, bits) * 2 > distance }
          end

          # How far a shape's points may lie from its middle along any one axis, in wholes, for the
          # near limit +near+ and the focal length +focal+, or nil where the chip cannot turn any.
          def self.reach(near:, focal:)
            bits = fewest_bits(near: near, focal: focal)
            (1 << 15) >> bits if bits
          end

          # Why the chip's loop does not draw the `draw_place` +line+ of a shape of +points+ (three
          # numbers each), empty where it does. +:faces+, +:pack+, +:lit+ and +:perspective+ are
          # what the line asks for and the loop does not do yet; +:points+, +:size+ and +:near+ are
          # what the chip cannot hold; +:numbers+ is a faces table, +faces+, naming what the place
          # does not have (.face_numbers_out_of_range?).
          def self.slow_reasons(line, points, faces)
            view = line.view
            asked = { faces: line.faces, pack: line.faces_used, lit: line.lit,
                      perspective: view.perspective != Nodes::FillFace::PERSPECTIVE_NONE,
                      points: points.length / PlaceDrawing::POINT_STRIDE > MOST_POINTS,
                      numbers: face_numbers_out_of_range?(line, points, faces) }
            reasons = asked.filter_map { |reason, holds| reason if holds }
            reasons << :near unless fewest_bits(near: view.near, focal: view.focal)
            fits = point_bits(points, near: view.near, focal: view.focal)
            reasons << :size unless fits || reasons.last == :near
            reasons
          end

          # Does a face of the table +faces+ name a point or a picture the place of +line+ does not
          # have? Only a data pack's can, its numbers being the player's file's: the drawing holds
          # each to the last one as it reads it (PlaceDrawing), which the loop does not do.
          def self.face_numbers_out_of_range?(line, points, faces)
            point_numbers = 0...(points.length / PlaceDrawing::POINT_STRIDE)
            picture_numbers = 0...line.pictures.to_a.length
            (0...(faces.length / PlaceDrawing::FACE_STRIDE)).any? do |number|
              face = Face.read(faces, number)
              !picture_numbers.cover?(face.slot) ||
                !face.points.all? { |point| point_numbers.cover?(point) }
            end
          end

          # A `draw_place` line the loop does not draw, for a profile to name: the call in the
          # game, why (.slow_reasons), and how far from its middle a shape's points may lie at the
          # line's near limit (.reach).
          SlowLine = Data.define(:source, :reasons, :reach)

          # The middle of the ball holding +points+, which a shape's points are measured from.
          def self.middle_of(points) = PlaceDrawing::Reach.around(points.each_slice(3).to_a).middle

          # A fraction with sixteen bits, +number+, as one with +bits+, rounded to the nearest.
          def self.rounded(number, bits) = (number + (1 << (15 - bits))) >> (16 - bits)

          # The near limit as a depth the chip gives, rounded up: a point is behind it below this.
          def self.near_depth(near, bits) = (near + (1 << (16 - bits)) - 1) >> (16 - bits)

          # H, the chip's distance to the screen: the view's focal length in whole pixels, rounded
          # up. What is left over goes into the matrix's rows across and down.
          def self.projection_distance(focal) = (focal + PlaceDrawing::SUBPIXEL - 1) / PlaceDrawing::SUBPIXEL

          # The program's `draw_place` lines, in the order written.
          attr_reader :lines

          # +program+ is the game's: its places' points, and which of their pictures it changes as
          # it runs, are read from it. +polygon_fill+ fills the triangles as the chip does.
          def initialize(program, polygon_fill: PolygonFill.new)
            @polygon_fill = polygon_fill
            @lines = program.walk.select { |node| node.kind == :draw_place }
            tables = program.walk.select { |node| node.kind == :table }
            @tables = tables.to_h { |node| [node.name, node.values] }
            @changed_slots = program.walk.select { |node| node.kind == :list_set }
                                    .group_by(&:name)
                                    .transform_values { |writes| writes.map { |write| write.index.kind == :int && write.index.value } }
          end

          # Does the loop draw the `draw_place` +line+ (.slow_reasons)?
          def takes?(line) = reasons_of(line).empty?

          def takes_any? = lines.any? { |line| takes?(line) }

          # The lines the loop does not draw (SlowLine), in the order written.
          def slow_lines
            lines.filter_map do |line|
              reasons = reasons_of(line)
              next if reasons.empty?

              SlowLine.new(source: line.source, reasons: reasons,
                           reach: self.class.reach(near: line.view.near, focal: line.view.focal))
            end
          end

          private def reasons_of(line)
            points, faces = %i[points faces].map do |part|
              @tables.fetch(PlaceDrawing.name_of(line.place, part))
            end
            self.class.slow_reasons(line, points, faces)
          end

          # Draws one `draw_place` on +screen+ (a Reference::Framebuffer), held to its window and to
          # the area drawing is held to, as the graphics chip's drawing area holds it.
          def draw_place(screen, request)
            area = screen.area || [0, 0, screen.width, screen.height]
            left, top, right, bottom = clip_within(request.clip, area)
            return if left >= right || top >= bottom

            drawing_area = [left, top, right - 1, bottom - 1]
            triangles(request.with(clip: [left, top, right, bottom])).each do |sent|
              picture, pixels = request.pictures[sent.picture]
              @polygon_fill.paint(screen, sent.corners, drawing_area, picture, pixels)
            end
          end

          # The triangles the chip is sent for +request+, in order.
          def triangles(request)
            bits, kept = turn_points(request, viewer_in_shape(request))
            count = request.faces.length / PlaceDrawing::FACE_STRIDE
            (0...count).flat_map { |number| face_triangles(request, Face.read(request.faces, number), kept, bits) }
          end

          # Every point of +request+'s shape as the drawing keeps it (KeptPoint), in the points'
          # order.
          def kept_points(request) = turn_points(request, viewer_in_shape(request)).last

          # The records the loop reads, eight words a face: +faces+ the place's faces table,
          # +pictures+ a Picture for each of the place's pictures in order.
          #
          # Words 0 and 1: the corners' kept points, 1 and 0 then 2 and 3, a half each. Word 2: the
          # texture window. Word 3: the command. Word 4: corner 1's texel, with the colour table.
          # Word 5: corner 0's, with the page. Word 6: corners 2 and 3. Word 7: the face's number in
          # its high half.
          def records(place, faces:, pictures:)
            (0...(faces.length / PlaceDrawing::FACE_STRIDE)).map do |number|
              face = Face.read(faces, number)
              picture = pictures.fetch(face.slot)
              sent_as_is = !always_clipped?(place, face, picture)
              c0, c1, c2, c3 = face.points.map { |point| sent_as_is ? (point + 1) * KEPT_POINT_BYTES : 0 }
              t0, t1, t2, t3 = texels(face, picture).map { |u, v| u | (v << 8) }
              [c1 | (c0 << 16), c2 | (c3 << 16), picture.window, RECORD_COMMAND,
               t1 | picture.table, t0 | picture.page, t2 | (t3 << 16), number << 16]
            end
          end

          private

          def clip_within(clip, area)
            [[clip[0], area[0]].max, [clip[1], area[1]].max, [clip[2], area[2]].min, [clip[3], area[3]].min]
          end

          # Must a face of +place+ always go the slower way: its picture changed by the game, or its
          # places on the picture running further than the chip's texels reach?
          def always_clipped?(place, face, picture)
            changed = @changed_slots.fetch(PlaceDrawing.name_of(place, :slots), [])
            return true if changed.include?(face.slot) || changed.include?(false)

            [[1, picture.width], [2, picture.height]].any? do |field, size|
              least, most = face.corners.map { |corner| corner[field] >> 16 }.minmax
              most - (least & -size) > FacePieces::PICTURE_REACH
            end
          end

          # Each corner's place on the picture as the record holds it: whole texels, moved by whole
          # pictures to start between nought and the picture's size, each held to a byte.
          def texels(face, picture)
            whole = face.corners.map { |_, u, v| [u >> 16, v >> 16] }
            base_u = whole.map(&:first).min & -picture.width
            base_v = whole.map(&:last).min & -picture.height
            whole.map { |u, v| [[u - base_u, 255].min, [v - base_v, 255].min] }
          end

          def face_triangles(request, face, kept, bits)
            number = face.slot + request.slots[face.slot]
            number = number.clamp(0, request.pictures.length - 1)
            picture = request.pictures[number].first
            corners = face.points.map { |point| kept[point] }
            shape = Picture.new(width: picture.width, height: picture.height, window: 0, table: 0, page: 0)
            if !always_clipped?(request.line.place, face, shape) && corners.all? { |corner| drawable_by_chip?(corner) }
              quad_triangles(request.view, corners, texels(face, shape), number)
            else
              clipped_triangles(request, face, corners, shape, number, bits)
            end
          end

          # Is +corner+ one the chip draws from: no mark, and in the box?
          def drawable_by_chip?(corner)
            left, top, right, bottom = BOX
            corner.mark.nil? && corner.x.between?(left, right) && corner.y.between?(top, bottom)
          end

          def quad_triangles(view, corners, texels, number)
            return [] unless front?(view, corners)

            c0, c1, c2, c3 = corners.zip(texels).map { |corner, texel| [corner.x, corner.y, *texel] }
            [SentTriangle.new(picture: number, corners: [c1, c0, c2]), SentTriangle.new(picture: number, corners: [c0, c2, c3])]
          end

          # Which way a face of four unmarked corners is turned (see the class's note).
          def front?(view, corners)
            view.both_sides == 1 || diagonals_cross(*corners).positive?
          end

          # The cross product of a face's two diagonals: twice the area its corners go round on
          # the screen, above nought clockwise.
          def diagonals_cross(c0, c1, c2, c3)
            ((c2.x - c0.x) * (c3.y - c1.y)) - ((c3.x - c1.x) * (c2.y - c0.y))
          end

          def clipped_triangles(request, face, corners, picture, number, bits)
            return [] if corners.all?(&:behind?)

            list = clipped_corners(request.view, face, corners, bits)
            return [] if list.length < 3

            FacePieces.triangles(corners: list, edges: request.clip, spans: Nodes::FillFace::PERSPECTIVE_NONE,
                                 width: picture.width, height: picture.height, box: BOX)
                      .map { |triangle| SentTriangle.new(picture: number, corners: triangle.corners) }
          end

          # The corners a slower face is cut to, as the corner list holds them ([x, y, u, v, w,
          # light], x and y in sixteenths of a pixel), or none for a face seen from behind.
          def clipped_corners(view, face, corners, bits)
            uvs = face.corners.map { |_, u, v| [u, v] }
            if corners.none?(&:mark)
              return [] unless front?(view, corners)

              return corners.zip(uvs).map { |corner, uv| [corner.x * 16, corner.y * 16, *uv, 0, 0] }
            end

            list = cut_at_near(view, corners, uvs, bits)
            view.both_sides == 1 || polygon_area(list).positive? ? list : []
          end

          def cut_at_near(view, corners, uvs, bits)
            near = self.class.near_depth(view.near, bits)
            (0...PlaceDrawing::CORNERS).flat_map do |k|
              after = (k + 1) % PlaceDrawing::CORNERS
              here = corners[k].behind? ? [] : [screen_corner(view, corners[k], uvs[k])]
              next here if corners[k].behind? == corners[after].behind?

              front, back = corners[k].behind? ? [after, k] : [k, after]
              here + [cut_corner(view, corners[front].turned, corners[back].turned, uvs[front], uvs[back], near)]
            end
          end

          def screen_corner(view, corner, uv)
            x, y = corner.mark ? screen_position(view, *corner.turned) : [corner.x * 16, corner.y * 16]
            [x, y, *uv, 0, 0]
          end

          # The corner where the edge from a corner in front to one behind crosses the near limit.
          def cut_corner(view, front, back, front_uv, back_uv, near)
            share = Int32.div_fix(Int32.sub(near, front[2]), Int32.sub(back[2], front[2]), 16)
            between = ->(from, to) { Int32.add(from, Int32.mul_fix(Int32.sub(to, from), share, 16)) }
            x, y = screen_position(view, between.call(front[0], back[0]), between.call(front[1], back[1]), near)
            [x, y, between.call(front_uv[0], back_uv[0]), between.call(front_uv[1], back_uv[1]), 0, 0]
          end

          # Where the processor puts a turned point on the screen, in sixteenths of a pixel.
          def screen_position(view, across, down, ahead)
            focal = self.class.projection_distance(view.focal) * PlaceDrawing::SUBPIXEL
            [[across, view.middle_x], [down, view.middle_y]].map do |offset, middle|
              spot = Int32.add(middle, Int32.mul_fix(Int32.div_fix(offset, ahead, 16), focal, 16))
              spot.clamp(-PlaceDrawing::LANDING_LIMIT, PlaceDrawing::LANDING_LIMIT)
            end
          end

          # Twice the area the corners of +list+ go round, above nought clockwise: the sum the
          # framework's own statements make (PlaceDrawing#front_test).
          def polygon_area(list)
            first_x, first_y = list.first
            from_first = list.map { |x, y| [Int32.sub(x, first_x), Int32.sub(y, first_y)] }
            from_first.each_with_index.reduce(0) do |sum, ((x, y), at)|
              next_x, next_y = from_first[(at + 1) % from_first.length]
              Int32.add(sum, Int32.sub(Int32.mul_fix(x, next_y, 8), Int32.mul_fix(next_x, y, 8)))
            end
          end

          # The viewer the drawing turns by: the game's, moved into the shape's own arrows where the
          # game puts the shape somewhere (PlaceDrawing#stance_handover_statements).
          def viewer_in_shape(request)
            viewer = request.viewer
            stance = request.stance
            return viewer unless stance

            from = viewer.spot.zip(stance.spot).map { |at, spot| Int32.sub(at, spot) }
            return PlaceDrawing::Stance.new(spot: from, arrows: viewer.arrows) unless stance.turned?

            PlaceDrawing::Stance.new(spot: stance.arrows.map { |arrow| dot(from, arrow) },
                                     arrows: viewer.arrows.map { |mine| stance.arrows.map { |arrow| dot(mine, arrow) } })
          end

          def dot(numbers, arrow)
            numbers.zip(arrow).reduce(0) { |sum, (number, part)| Int32.add(sum, Int32.mul_fix(number, part, 16)) }
          end

          # The shape's points turned by the chip for +viewer+: [the fraction bits they were packed
          # with, a KeptPoint for each].
          def turn_points(request, viewer)
            view = request.view
            bits = self.class.point_bits(request.points, near: view.near, focal: view.focal)
            middle = self.class.middle_of(request.points)
            chip = configured_gte(view, viewer, middle, bits)
            near = self.class.near_depth(view.near, bits)
            kept = request.points.each_slice(3).map do |point|
              turn_point(chip, point.zip(middle).map { |at, mid| self.class.rounded(at - mid, bits) }, near)
            end
            [bits, kept]
          end

          # The chip with the matrix, the translation and the screen set for a drawing: the matrix's
          # rows are the viewer's right and down arrows, each stretched by what H leaves of the
          # focal length, and its ahead arrow; the translation is the shape's middle as the viewer
          # sees it. The half pixel added to the screen's middle makes the chip's rounding down
          # round to the nearest pixel, as FacePieces rounds.
          def configured_gte(view, viewer, middle, bits)
            distance = self.class.projection_distance(view.focal)
            stretch = (view.focal << 12) / distance
            right, up, ahead = viewer.arrows
            down = up.map { |part| Int32.sub(0, part) }
            from = middle.zip(viewer.spot).map { |mid, spot| Int32.sub(mid, spot) }
            chip = GTE.new
            rows = [right, down].map { |arrow| arrow.map { |part| Int32.mul_fix(part, stretch, 16) } } << ahead
            write_matrix(chip, rows.flatten.map { |part| (part + 8) >> 4 })
            moved = [Int32.mul_fix(dot(from, right), stretch, 16), Int32.mul_fix(dot(from, down), stretch, 16), dot(from, ahead)]
            %i[trx try trz].zip(moved) { |register, number| chip.write(register, self.class.rounded(number, bits)) }
            chip.write(:ofx, (view.middle_x + (PlaceDrawing::SUBPIXEL / 2)) << 12)
            chip.write(:ofy, (view.middle_y + (PlaceDrawing::SUBPIXEL / 2)) << 12)
            chip.write(:h, distance)
            chip.write(:dqa, 0)
            chip.write(:dqb, 0)
            chip
          end

          def write_matrix(chip, numbers)
            %i[rt11_12 rt13_21 rt22_23 rt31_32 rt33].zip(numbers.each_slice(2)) do |register, (low, high)|
              chip.write(register, (low & 0xFFFF) | (((high || 0) & 0xFFFF) << 16))
            end
          end

          def turn_point(chip, offset, near)
            x, y, z = offset
            chip.write(:vxy0, (x & 0xFFFF) | ((y & 0xFFFF) << 16))
            chip.write(:vz0, z)
            chip.rtps
            depth = chip.read(:sz3)
            mark = if depth < near
                     :behind
                   elsif chip.read(:flag).anybits?(1 << 31)
                     :limited
                   end
            screen = chip.read(:sxy2)
            turned = %i[mac1 mac2 mac3].map { |register| Int32.wrap(chip.read(register)) }
            KeptPoint.new(mark: mark, x: signed_half(screen), y: signed_half(screen >> 16), depth: depth, turned: turned)
          end

          def signed_half(word) = ((word & 0xFFFF) ^ 0x8000) - 0x8000
        end
      end
    end
  end
end
