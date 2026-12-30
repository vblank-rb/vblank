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
        # A face whose four corners have no mark and lie in the BOX, and in perspective is far
        # enough to be one piece, is sent to the graphics chip as one quadrangle from its own
        # corners, its picture's places read from its record. The chip
        # draws a quadrangle as two triangles, its first three corners and its last three (psx-spx,
        # "GPU Render Polygon Commands"), so the corners are given in the order 1, 0, 2, 3 to make
        # the triangles the face's halves either side of the diagonal from corner 0 to corner 2.
        #
        # A face of a line in perspective is cut into equal pieces in its own space
        # (PS1::NearPieces), each sent as a quadrangle from points the chip turns, lit or not.
        # A face the loop cannot send, its picture changed to one of another size or running past
        # the chip's texels, goes the slower way: cut at the near limit, its marked corners worked
        # out by the processor, then clipped to the BOX and sent as triangles, in perspective cut
        # into cells (PS1::FacePieces). A line the loop does not take at all goes that way too: a
        # place read from a data pack with `faces_used:`, one naming a point or a picture it does
        # not have, or one with too many points or too big for the chip's numbers (.slow_reasons),
        # and a lit line whose game adds to or takes from its list of point lights. So
        # PS1::FacePieces and its cells stay while any face or line is drawn so.
        #
        # ### The far edge of a picture
        #
        # The chip rounds a place on a picture to the nearest texel, so a corner naming the
        # picture's size reaches that texel on the face's last pixels, and the texture window
        # brings it round to the first (psx-spx, "GPU Texture Window"). A small picture that no
        # face repeats (#bordered_pictures) is instead kept with a border, one more column and row
        # holding copies of its last ones, and its faces are drawn with the window off, their
        # corners counted from where it lies in its page. Every other picture keeps the window:
        # where a face repeats it that wrap is what is wanted, though a face showing it once then
        # has its first row and column past its far edges, on the last pixels.
        #
        # A border takes video memory, so a picture longer than MOST_BORDERED_SIDE_TEXELS either
        # way has none, and a game whose pictures fit only without borders is built without them
        # (PS1#build).
        #
        # ### When a face in perspective is one piece
        #
        # The chip steps a picture straight across a triangle, so a face whose depth changes a lot
        # for its size bends its picture. A face in perspective is one piece only from the depth
        # no edge of it is cut (NearPieces.uncut_depth), worked out when the program is built: a
        # face beside it then cuts the edge they share no more than it does.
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
          include NearPieces

          MOST_TRIANGLE_WIDTH = FacePieces::MOST_TRIANGLE_WIDTH
          MOST_TRIANGLE_HEIGHT = FacePieces::MOST_TRIANGLE_HEIGHT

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
          # sixteen bits. They are the fewest at which a step of one in a point is under two pixels
          # at the near limit, which is also what the chip needs to divide for a point just past it:
          # nine at the near limit and view angle a line has when it gives none. Fewer bits reach
          # farther, a shape from its middle and the chip from the viewer; more keep a picture
          # steady close up. A shape too big for that count takes fewer, down to FEWEST_BITS.
          MOST_BITS = 12
          FEWEST_BITS = 8

          # How far a shape's points may lie from its middle along any one axis, in wholes.
          FARTHEST_POINT_WHOLES = (1 << 15) >> FEWEST_BITS

          # A record's command: a quadrangle, opaque, with a picture shown as it is (psx-spx, "GPU
          # Render Polygon Commands").
          RECORD_COMMAND = 0x2D00_0000
          # A lit record's command: shaded, four points, opaque, the picture's colours multiplied
          # by the colour stepped across them (psx-spx, "GPU Render Polygon Commands").
          LIT_RECORD_COMMAND = 0x3C00_0000

          # One triangle the chip is sent: the number of its picture among the place's, and three
          # corners [x, y, u, v] (pixels and the picture's texels).
          SentTriangle = Data.define(:picture, :corners)

          # A point as a drawing keeps it: +mark+ nil, :behind or :limited; +x+ and +y+ the pixel it
          # lands on (read only where there is no mark); +depth+ how far ahead, as the chip's SZ;
          # and +turned+, the chip's MAC1 to MAC3, across, down and ahead.
          KeptPoint = Data.define(:mark, :x, :y, :depth, :turned) do
            def behind? = mark == :behind
          end

          # A shape's points as a drawing turns them: the fraction bits they were packed with, each
          # packed point (+vectors+, three numbers), and each kept point (KeptPoint).
          Turned = Data.define(:bits, :vectors, :points)

          # What a record holds of a picture: its size, its texture window, and its colour table and
          # page as a triangle's corners carry them (the high halves of their words). +bordered+, it
          # is kept with a border (#bordered_pictures), and +u+ and +v+ are where it lies in its
          # page, which its corners are counted from. +command+ is the bits a see-through picture
          # adds to its face's command.
          Picture = Data.define(:width, :height, :window, :table, :page, :u, :v, :bordered, :command) do
            def initialize(width:, height:, window:, table:, page:, u: 0, v: 0, bordered: false, command: 0) = super
          end

          # Where a place's faces table keeps a face's corners: [point, u, v] for each of the four,
          # after its slot.
          Face = Data.define(:slot, :corners) do
            def self.read(faces, number)
              at = number * PlaceDrawing::FACE_STRIDE
              corners = Array.new(PlaceDrawing::CORNERS) do |k|
                faces[at + 1 + (k * PlaceDrawing::CORNER_FIELDS), PlaceDrawing::CORNER_FIELDS]
              end
              new(slot: faces[at + PlaceDrawing::FACE_SLOT], corners: corners)
            end

            def points = corners.map(&:first)
          end

          # The fraction bits to pack +points+ (three numbers each) with for a drawing with the near
          # limit +near+ and the focal length +focal+ (PlaceDrawing::View's), or nil where the
          # shape is too big for sixteen bits with FEWEST_BITS of them a fraction.
          def self.point_bits(points, near:, focal:)
            middle = middle_of(points)
            extent = points.each_slice(3).flat_map { |point| point.zip(middle).map { |at, mid| (at - mid).abs } }.max
            fitting = MOST_BITS.downto(FEWEST_BITS).find { |bits| rounded(extent, bits) <= 0x7FFF }
            return unless fitting

            [fitting, [dividing_bits(near: near, focal: focal), FEWEST_BITS].max].min
          end

          # The fewest fraction bits at which the chip can divide for every point in front of the
          # near limit +near+, seen with the focal length +focal+ (psx-spx, "GTE Division
          # Inaccuracy"), or the most where no count of them can.
          def self.dividing_bits(near:, focal:)
            distance = projection_distance(focal)
            (0..MOST_BITS).find { |bits| near_depth(near, bits) * 2 > distance } || MOST_BITS
          end

          # Why the chip's loop does not draw the `draw_place` +line+ of a shape of +points+ (three
          # numbers each), empty where it does. +:pack+ is what the line asks for and
          # the loop does not do yet; +:points+ and +:size+ are what the chip cannot hold;
          # +:numbers+ is a faces table, +faces+, naming what the place does not have
          # (.face_numbers_out_of_range?).
          def self.slow_reasons(line, points, faces)
            view = line.view
            asked = { pack: line.faces_used,
                      in_run: line.in_run,
                      points: points.length / PlaceDrawing::POINT_STRIDE > MOST_POINTS,
                      numbers: face_numbers_out_of_range?(line, points, faces) }
            reasons = asked.filter_map { |reason, holds| reason if holds }
            reasons << :size unless point_bits(points, near: view.near, focal: view.focal)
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

          # How every line of one place cuts its near faces, so that faces two of them draw cut the
          # edge they share alike: the finest quarter pixels any line asks to be off, and whether
          # any line draws lit.
          CutRule = Data.define(:allowed, :lit) do
            def self.of(lines)
              new(allowed: lines.map { |line| NearPieces.allowed_quarter_pixels(line.view.perspective) }.min,
                  lit: lines.any?(&:lit))
            end
          end

          # A `draw_place` line the loop does not draw, for a profile to name: the call in the
          # game and why (.slow_reasons).
          SlowLine = Data.define(:source, :reasons)

          # The middle of the ball holding +points+, which a shape's points are measured from.
          def self.middle_of(points) = PlaceDrawing::Reach.around(points.each_slice(3).to_a).middle

          # One over how far ahead a corner +depth+ of the chip's ahead is, its points packed with
          # +bits+, as a corner of a face in perspective carries it (PlaceDrawing#nearness).
          def self.nearness(depth, bits)
            Int32.div_fix(1 << 16, Int32.shift_left(depth, 16 - bits), 26)
          end

          # A fraction with sixteen bits, +number+, as one with +bits+, rounded to the nearest.
          def self.rounded(number, bits) = (number + (1 << (15 - bits))) >> (16 - bits)

          # The near limit as a depth the chip gives, rounded up: a point is behind it below this.
          def self.near_depth(near, bits) = (near + (1 << (16 - bits)) - 1) >> (16 - bits)

          # H, the chip's distance to the screen: the view's focal length in whole pixels, rounded
          # up. What is left over goes into the matrix's rows across and down.
          def self.projection_distance(focal) = (focal + PlaceDrawing::SUBPIXEL - 1) / PlaceDrawing::SUBPIXEL

          # The program's `draw_place` lines, in the order written. A tree built by hand can hold
          # a line with its statements and no tables for its place: that is drawn by its
          # statements, and is not one of these.
          attr_reader :lines

          # +program+ is the game's: its places' points, and which of their pictures it changes as
          # it runs, are read from it. +polygon_fill+ fills the triangles as the chip does.
          # The longest side, in texels, of a picture kept with a border. A page is 256 texels
          # across and down, so two pictures of 128 lie side by side in one and two of 129 do not: a
          # border there halves what fits each way, where on 64 it takes about a quarter.
          MOST_BORDERED_SIDE_TEXELS = 64

          # +borders+ false, no picture is kept with a border (#bordered_pictures).
          def initialize(program, polygon_fill: PolygonFill.new, borders: true, fog: FaceFog.new)
            @fog = fog
            @polygon_fill = polygon_fill
            @borders = borders
            tables = program.walk.select { |node| node.kind == :table }
            @tables = tables.to_h { |node| [node.name, node.values] }
            # A line whose shape a run keeps draws nothing; the run's `draw_place` of it does.
            @draws = program.walk.select { |node| node.kind == :draw_place && !node.in_run }
            @kept = []
            @lines = @draws.select { |node| tables_given?(node) }
            @cut_rules = @lines.group_by(&:place).transform_values { |lines| CutRule.of(lines) }
            @resized_lists = Accesses.lists_resized_once_made(program.walk)
            pictures = program.walk.select { |node| node.kind == :bitmap }
            @picture_sizes = pictures.to_h { |node| [node.name, [node.width, node.height]] }
            @changed_slots = program.walk.select { |node| node.kind == :list_set }
                                    .group_by(&:name)
                                    .transform_values { |writes| writes.map { |write| write.index.kind == :int && write.index.value } }
          end

          # Are all the pictures +line+'s place can show of one size? A face's places on its picture
          # are then the same whichever it shows.
          def one_picture_size?(line)
            sizes = line.pictures.to_a.map { |name| @picture_sizes[name] }
            sizes.all? && sizes.uniq.one?
          end

          # Can slot +slot+ of +line+'s place be pointed at another picture than its own? A line
          # that names where its one-pixel slots start (Nodes::DrawPlace#one_pixel_slots_from)
          # works out which slot it writes only from there on.
          def slot_changes?(line, slot)
            changed = @changed_slots.fetch(PlaceDrawing.name_of(line.place, :slots), [])
            return true if changed.include?(slot)

            changed.include?(false) && (!line.one_pixel_slots_from || one_pixel_slot?(line, slot))
          end

          # Is +slot+ one of +line+'s that only ever shows pictures of one pixel?
          def one_pixel_slot?(line, slot) = !line.one_pixel_slots_from.nil? && slot >= line.one_pixel_slots_from

          # Does the loop draw the `draw_place` +line+ (.slow_reasons)?
          def takes?(line)
            return false if line.keeps && !sends_faces?

            !line.in_run && tables_given?(line) && reasons_of(line).empty?
          end

          # Does the loop keep the faces of the shapes a run sorts together, and send them in
          # their order (IR::PlaceRun.send_faces_routine)? Only where it draws every such shape.
          def sends_faces?
            return @sends_faces if defined?(@sends_faces)

            kept = @draws.select(&:keeps)
            @sends_faces = kept.any? && kept.all? { |line| tables_given?(line) && reasons_of(line).empty? }
          end

          def takes_any? = lines.any? { |line| takes?(line) }

          # The pictures kept with a border and drawn with no texture window, by name: every face
          # that can show one keeps its places on it within the picture, the game changes no
          # picture of a slot it is in, and neither of its sides is longer than
          # MOST_BORDERED_SIDE_TEXELS.
          def bordered_pictures
            @bordered_pictures ||= begin
              shown = @draws.flat_map { |line| line.pictures.to_a }.uniq
              windowed = @draws.flat_map { |line| windowed_pictures(line) }
              small = shown.select { |name| @picture_sizes.fetch(name).max <= MOST_BORDERED_SIDE_TEXELS }
              (@borders ? small - windowed : []).to_set.freeze
            end
          end

          # The pictures +line+ shows that keep the texture window.
          private def windowed_pictures(line)
            names = line.pictures.to_a
            return names unless tables_given?(line)

            # A face naming no picture of the line's, which only a data pack's can, shows one of
            # them all the same (.face_numbers_out_of_range?), so each may be repeated by it.

            faces = @tables.fetch(PlaceDrawing.name_of(line.place, :faces))
            (0...(faces.length / PlaceDrawing::FACE_STRIDE)).flat_map do |number|
              face = Face.read(faces, number)
              if slot_changes?(line, face.slot)
                next one_pixel_slot?(line, face.slot) ? names.select { @picture_sizes.fetch(_1) == [1, 1] } : names
              end
              next names unless (0...names.length).cover?(face.slot)

              name = names.fetch(face.slot)
              within_picture?(face, @picture_sizes.fetch(name)) ? [] : [name]
            end
          end

          private def within_picture?(face, size)
            face.corners.all? { |_, u, v| u.between?(0, size[0] << 16) && v.between?(0, size[1] << 16) }
          end

          # The lines the loop does not draw (SlowLine), in the order written.
          def slow_lines
            lines.filter_map do |line|
              reasons = reasons_of(line)
              next if reasons.empty?

              SlowLine.new(source: line.source, reasons: reasons)
            end
          end

          private def tables_given?(line)
            %i[points faces].all? { |part| @tables.key?(PlaceDrawing.name_of(line.place, part)) }
          end

          private def reasons_of(line)
            points, faces = %i[points faces].map do |part|
              @tables.fetch(PlaceDrawing.name_of(line.place, part))
            end
            reasons = self.class.slow_reasons(line, points, faces)
            reasons << :point_lights if point_lights_move?(line)
            reasons
          end

          # Does the game add to or take from the list a lit +line+'s point lights are in? Its
          # items then move among its slots, and the loop reads each point's from a fixed one.
          private def point_lights_move?(line)
            line.lit && line.point_lights && @resized_lists.include?(line.point_lights)
          end

          # The view the loop draws +line+ through: its own, but never in perspective into fog,
          # where a face is drawn as one (PS1::FaceFog).
          def view_of(line) = line.fog ? line.view.with(perspective: Nodes::FillFace::PERSPECTIVE_NONE) : line.view

          # Draws one `draw_place` on +screen+ (a Reference::Framebuffer), held to its window and to
          # the area drawing is held to, as the graphics chip's drawing area holds it.
          def draw_place(screen, request)
            area = screen.area || [0, 0, screen.width, screen.height]
            left, top, right, bottom = clip_within(request.clip, area)
            return if left >= right || top >= bottom

            request = in_fog(request.with(clip: [left, top, right, bottom]))
            paint(screen, request, triangles(request), [left, top, right - 1, bottom - 1])
          end

          private def in_fog(request)
            return request unless request.line.fog

            request.with(view: request.view.with(perspective: Nodes::FillFace::PERSPECTIVE_NONE, fogged: 1))
          end

          private def paint(screen, request, sent_triangles, drawing_area)
            sent_triangles.each do |sent|
              next @polygon_fill.paint_blended(screen, sent.corners, drawing_area) if request.line.fog

              picture, pixels = request.pictures[sent.picture]
              screen.painting_see_through(picture.shares) do
                @polygon_fill.paint(screen, sent.corners, drawing_area, picture, pixels,
                                    bordered: bordered?(request, sent.picture))
              end
            end
          end

          # How the loop keeps +face+: :linked, its command written to be linked in its turn;
          # :port, drawn at its turn by the slower way; or nil, not drawn at all. The same tests in
          # the same order as the loop's (Runtime::PlaceLoop#emit_face): the box, then the side the
          # face is seen from, the window, and the depth it is one piece from.
          private def way_kept(request, face, turned, caps, cut:)
            request = straight_if_see_through(request, face)
            corners = face.points.map { |point| turned.points[point] }
            return :port if always_clipped?(request.line, face, shape_of(request, picture_number(request, face)))
            # A face with every corner behind the viewer leaves no marker to be drawn by: the loop
            # passes it over (Runtime::PlaceLoop#emit_all_behind_passed_over). One always clipped
            # names no points to be asked about, so it has its marker.
            return if corners.all? { |corner| corner.mark == :behind }
            return :port if cut || !corners.all? { |corner| drawable_by_chip?(corner) }
            return unless front?(request.view, corners)
            return if outside_window?(request.clip, corners)
            return :linked if request.view.perspective == Nodes::FillFace::PERSPECTIVE_NONE

            far_enough?(request, face, corners, turned, caps) ? :linked : :port
          end

          private def outside_window?(clip, corners)
            left, top, right, bottom = clip
            corners.all? { |c| c.x < left } || corners.all? { |c| c.x > right } ||
              corners.all? { |c| c.y < top } || corners.all? { |c| c.y > bottom }
          end

          # The slot of face +number+: how far ahead the four points it takes its depth from are,
          # a quarter of each added, as IR::PlaceDrawing works it out.
          private def slot_of(request, number)
            viewer = viewer_in_shape(request)
            depth = depth_points_of(request.faces, request.line.depth_points, number).reduce(0) do |sum, point|
              at = request.points[point * PlaceDrawing::POINT_STRIDE, PlaceDrawing::POINT_STRIDE]
              from = at.zip(viewer.spot).map { |part, spot| Int32.sub(part, spot) }
              Int32.add(sum, dot(from, viewer.arrows.last) >> 2)
            end
            DepthSlots.of(depth)
          end

          # A face kept to be sent with others': its slot (IR::DepthSlots), the run's number for
          # its shape, and what the chip is sent for it, or nil for a face that goes to the port,
          # which is drawn by drawing its shape again for that face alone.
          Kept = Data.define(:slot, :thing, :face, :triangles, :request, :area)

          # Keeps the faces of +request+'s shape, the run's +thing+th, for #send_faces: those the
          # loop writes a command for, and those it leaves for the port, in the faces' order.
          def keep_place(screen, request, thing)
            area = screen.area || [0, 0, screen.width, screen.height]
            left, top, right, bottom = clip_within(request.clip, area)
            return if left >= right || top >= bottom

            request = in_fog(request.with(clip: [left, top, right, bottom]))
            turned = turn_points(request, viewer_in_shape(request))
            caps = caps_of(request)
            # The faces kept are sent under one drawing area, so those of a shape whose window
            # cuts into it are each drawn in their turn, under the window.
            cut = [left, top, right, bottom] != area
            face_numbers(request).each do |number|
              face = Face.read(request.faces, number)
              way = way_kept(request, face, turned, caps[number], cut: cut)
              next unless way

              triangles = face_triangles(request, face, turned, caps[number]) if way == :linked
              @kept << Kept.new(slot: slot_of(request, number), thing: thing, face: number, triangles: triangles,
                                request: request, area: [left, top, right - 1, bottom - 1])
            end
          end

          # The faces kept, painted farthest slot first and in the order kept within one. The
          # block is handed the shape's number for each face that goes to the port, and draws it
          # (#draw_place then draws that face alone).
          def send_faces(screen)
            kept = @kept.sort_by.with_index { |face, at| [-face.slot, at] }
            @kept = []
            kept.each do |face|
              next paint(screen, face.request, face.triangles, face.area) if face.triangles

              @only_face = face.face
              yield face.thing
              @only_face = nil
            end
          end

          # The four points face +number+ of +faces+ (a place's table) takes its depth from: its
          # own, or those the table +depth_points+ gives it.
          def depth_points_of(faces, depth_points, number)
            return Face.read(faces, number).points unless depth_points

            @tables.fetch(depth_points)[number * PlaceDrawing::CORNERS, PlaceDrawing::CORNERS]
          end

          # The triangles the chip is sent for +request+, in order: every face of the place, or
          # the faces its list names, in the list's order, a number that names no face left out.
          def triangles(request)
            turned = turn_points(request, viewer_in_shape(request))
            caps = caps_of(request)
            face_numbers(request).flat_map do |number|
              face_triangles(request, Face.read(request.faces, number), turned, caps[number])
            end
          end

          # The numbers of the faces a drawing draws, in order.
          def face_numbers(request)
            return [@only_face] if @only_face

            every = 0...(request.faces.length / PlaceDrawing::FACE_STRIDE)
            (request.face_list&.select { |number| every.cover?(number) } || every).to_a
          end

          # Every point of +request+'s shape as the drawing keeps it (KeptPoint), in the points'
          # order.
          def kept_points(request) = turn_points(request, viewer_in_shape(request)).points

          # Does the loop send face +number+ of +request+ as one quadrangle from its own corners:
          # every corner in the BOX with no mark, and far enough to be one piece in perspective?
          def one_piece?(request, number)
            turned = turn_points(request, viewer_in_shape(request))
            face = Face.read(request.faces, number)
            sent_as_one?(request, face, shape_of(request, picture_number(request, face)), turned, caps_of(request)[number])
          end

          # The records +line+'s loop reads, eight words a face, eleven on a lit line: +faces+ its
          # place's faces table, +points+ its points, +pictures+ a Picture for each of its pictures
          # in order, and +levels+ its shading's, nought for a line not lit.
          #
          # Words 0 and 1: the corners' kept points, 1 and 0 then 2 and 3, a half each. Word 2: the
          # texture window. Word 3: the command. Word 4: corner 1's texel, with the colour table.
          # Word 5: corner 0's, with the page. Word 6: corners 2 and 3. Word 7: in perspective,
          # one less than the depth the face is one piece from (#one_piece_depth).
          #
          # On a lit line word 3 is the command with corner 1's colour, and words 8 to 10 are the
          # colours of corners 0, 2 and 3 (.corner_colors), each with no light the game adds.
          def records(line, faces:, points:, pictures:, levels: 0)
            vectors = packed_vectors(view_of(line), points)
            caps = face_caps(line, faces: faces, points: points, sizes: pictures)
            (0...(faces.length / PlaceDrawing::FACE_STRIDE)).map do |number|
              face = Face.read(faces, number)
              picture = pictures.fetch(face.slot)
              sent_as_is = !always_clipped?(line, face, picture)
              c0, c1, c2, c3 = face.points.map { |point| sent_as_is ? (point + 1) * KEPT_POINT_BYTES : 0 }
              t0, t1, t2, t3 = texels(face, picture).map { |u, v| (u + picture.u) | ((v + picture.v) << 8) }
              # A see-through face is one piece from any depth (#straight_if_see_through).
              depth = vectors && picture.command.zero? ? one_piece_depth(line.view, face, vectors, line, caps[number]) : 0
              words = [c1 | (c0 << 16), c2 | (c3 << 16), picture.window, RECORD_COMMAND | picture.command,
                       t1 | picture.table, t0 | picture.page, t2 | (t3 << 16), depth]
              levels.zero? ? words : lit_words(words, self.class.corner_colors(face, nil, levels))
            end
          end

          # What +line+'s loop works out its edges' counts from (NearPieces.edge_measure): for
          # each face of +faces+, the weight and the least change of its top, right, bottom and
          # left edges.
          def edge_measures(line, faces:, points:, sizes:)
            vectors, = packed_vectors(line.view, points)
            face_caps(line, faces: faces, points: points, sizes: sizes).each_with_index.map do |caps, number|
              corners = Face.read(faces, number).points.map { |point| vectors[point] }
              NearPieces::EDGES.zip(caps.plain_edges).flat_map do |(a, b), plain|
                allowed = NearPieces.edge_allowed(cut_rule(line).allowed, plain)
                edge = NearPieces.edge_measure(corners[a], corners[b], focal: line.view.focal, allowed: allowed)
                [edge.weight, edge.least_change]
              end
            end
          end

          # The colour of each corner of +face+ under a shading of +levels+ levels, with the
          # light +point_lights+ adds to its points (nil where the game adds none), a number from
          # nought to FacePieces::FULL_COLOR for red, green and blue alike, as the interpreter
          # rounds it (FacePieces.corner_from_list).
          def self.corner_colors(face, point_lights, levels)
            corner_lights(face, point_lights).map do |light|
              FacePieces.corner_color(FacePieces.corner_shade(light, levels))
            end
          end

          # The light at each corner of +face+: its own, and what the game adds to its point.
          def self.corner_lights(face, point_lights)
            face.corners.map do |point, _, _, light|
              point_lights ? Int32.add(light, point_lights[point]) : light
            end
          end

          private

          # How +line+'s near faces are cut.
          def cut_rule(line) = @cut_rules.fetch(line.place)

          # +words+, a record's eight, as a lit line's record: the command a shaded one with the
          # colour +colors+ has for corner 1, and the other corners' colours after. Three bytes a
          # colour: red, green and blue.
          def lit_words(words, colors)
            c0, c1, c2, c3 = colors.map { |grey| grey * 0x010101 }
            words[3] = LIT_RECORD_COMMAND | (words[3] & Console::PS1Hardware::GP0_SEMI_TRANSPARENT) | c1
            words + [c0, c2, c3]
          end

          # What a drawing through +view+ packs +points+ to, a vector each, and the bits of it, or
          # nil for a view with no perspective.
          def packed_vectors(view, points)
            return if view.perspective == Nodes::FillFace::PERSPECTIVE_NONE

            bits = self.class.point_bits(points, near: view.near, focal: view.focal)
            [packed(points, self.class.middle_of(points), bits), bits]
          end

          # The depth +face+ is one piece from, as its record holds it: one less, and held to the
          # most the chip gives, which no corner then passes. It is the depth no edge of it is cut
          # from (NearPieces.uncut_depth): nought for a face of one texel none of whose edges a
          # neighbour cuts, which is then sent from any depth the chip can draw it at.
          def one_piece_depth(view, face, packed, line, caps)
            vectors, = packed
            corners = face.points.map { |point| vectors[point] }
            depth = NearPieces.uncut_depth(corners, caps, focal: view.focal, allowed: cut_rule(line).allowed)
            (depth - 1).clamp(0, 0xFFFF)
          end

          # Picture +number+ of +request+ as the rules read it where no record is made: its size,
          # and whether it is kept with a border.
          def shape_of(request, number)
            picture = request.pictures[number].first
            Picture.new(width: picture.width, height: picture.height, window: 0, table: 0, page: 0,
                        bordered: bordered?(request, number))
          end

          def bordered?(request, number) = bordered_pictures.include?(request.line.pictures.to_a[number])

          def picture_number(request, face)
            (face.slot + request.slots[face.slot]).clamp(0, request.pictures.length - 1)
          end

          # Is +face+, showing +picture+, sent as one quadrangle from its own corners?
          def sent_as_one?(request, face, picture, turned, caps)
            corners = face.points.map { |point| turned.points[point] }
            return false if always_clipped?(request.line, face, picture)
            return false unless corners.all? { |corner| drawable_by_chip?(corner) }
            return true if request.view.perspective == Nodes::FillFace::PERSPECTIVE_NONE

            far_enough?(request, face, corners, turned, caps)
          end

          def far_enough?(request, face, corners, turned, caps)
            depth = one_piece_depth(request.view, face, [turned.vectors, turned.bits], request.line, caps)
            corners.map(&:depth).min > depth
          end

          def clip_within(clip, area)
            [[clip[0], area[0]].max, [clip[1], area[1]].max, [clip[2], area[2]].min, [clip[3], area[3]].min]
          end

          # Must a face of +line+'s always go the slower way: its picture changed by the game to one
          # that may be of another size, or its places on the picture running further than the
          # chip's texels reach?
          def always_clipped?(line, face, picture)
            # A fogged face shows no picture.
            return false if line.fog

            changes = slot_changes?(line, face.slot) && !one_pixel_slot?(line, face.slot)
            return true if changes && !one_picture_size?(line)

            [[1, picture.width], [2, picture.height]].any? do |field, size|
              least, most = face.corners.map { |corner| corner[field] >> 16 }.minmax
              most - (least & -size) > FacePieces::PICTURE_REACH
            end
          end

          # Each corner's place on the picture as the record holds it: whole texels, moved by whole
          # pictures to start between nought and the picture's size, each held to a byte.
          # A bordered picture's are as the face gives them, within it, and never moved.
          def texels(face, picture)
            whole = face.corners.map { |_, u, v| [u >> 16, v >> 16] }
            return whole if picture.bordered
            base_u = whole.map(&:first).min & -picture.width
            base_v = whole.map(&:last).min & -picture.height
            whole.map { |u, v| [[u - base_u, 255].min, [v - base_v, 255].min] }
          end

          def face_triangles(request, face, turned, caps)
            request = straight_if_see_through(request, face)
            number = picture_number(request, face)
            shape = shape_of(request, number)
            corners = face.points.map { |point| turned.points[point] }
            if sent_as_one?(request, face, shape, turned, caps)
              quad_triangles(request, face, corners, texels(face, shape), number, turned.bits)
            elsif cut_in_pieces?(request, face, turned, caps)
              piece_triangles(request, face, turned, caps)
            else
              clipped_triangles(request, face, corners, shape, number, turned.bits)
            end
          end

          # +request+ without perspective where +face+ is see-through. Such a face is of one color,
          # so perspective has nothing to change in its picture, and cutting it for perspective
          # would show: the corners of the pieces are whole pixels, so thin pieces can lie over each
          # other, and the chip mixes a pixel once for each.
          private def straight_if_see_through(request, face)
            return request unless request.pictures[picture_number(request, face)].first.shares

            request.with(view: request.view.with(perspective: Nodes::FillFace::PERSPECTIVE_NONE))
          end

          # How many levels the shading +request+ is lit by has, nought for a drawing not lit.
          def levels_of(request) = request.shading ? request.shading.level_count : 0

          # Is +corner+ one the chip draws from: no mark, and in the box?
          def drawable_by_chip?(corner)
            left, top, right, bottom = BOX
            corner.mark.nil? && corner.x.between?(left, right) && corner.y.between?(top, bottom)
          end

          def quad_triangles(request, face, corners, texels, number, bits)
            return [] unless front?(request.view, corners)
            return fogged_quad(request, face, corners, number, bits) if request.line.fog

            sent = corners.zip(texels).map { |corner, texel| [corner.x, corner.y, *texel] }
            levels = levels_of(request)
            unless levels.zero?
              colors = self.class.corner_colors(face, request.point_lights, levels)
              sent = sent.zip(colors).map { |corner, color| [*corner, color] }
            end
            c0, c1, c2, c3 = sent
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

            levels = levels_of(request)
            lights = levels.zero? ? [0, 0, 0, 0] : self.class.corner_lights(face, request.point_lights)
            list = clipped_corners(request.view, face, corners, lights, bits)
            return [] if list.length < 3
            return fogged_pieces(request, list, number, bits) if request.line.fog

            pieces = FacePieces.triangles(corners: list, edges: request.clip,
                                          spans: request.view.perspective, width: picture.width,
                                          height: picture.height, levels: levels, box: BOX,
                                          bordered: picture.bordered)
            pieces.map { |triangle| SentTriangle.new(picture: number, corners: triangle.corners) }
          end

          # A face the loop draws into fog: each corner's colour from its own depth, in the two
          # triangles of one quadrangle.
          def fogged_quad(request, face, corners, number, bits)
            reach = fog_reach(request, bits)
            levels = levels_of(request)
            grays = levels.zero? ? [] : self.class.corner_colors(face, request.point_lights, levels)
            c0, c1, c2, c3 = corners.each_with_index.map do |corner, k|
              [corner.x, corner.y, @fog.amount_at(corner.depth, reach), 0, grays[k]]
            end
            [[c1, c0, c2], [c0, c2, c3]].map { |triangle| fogged_triangle(request, number, triangle) }
          end

          # The corners a slower face of a fogged line is cut to, +list+, holding their depths
          # where a face in perspective has its nearness: each given its amount for its place
          # across a picture, and the face filled as the statements fill one (PS1::FaceFog).
          def fogged_pieces(request, list, number, bits)
            reach = fog_reach(request, bits)
            corners = list.map { |x, y, _, _, depth, light| [x, y, @fog.amount_at(depth, reach) << 16, 0, depth, light] }
            FacePieces.triangles(corners: corners, edges: request.clip, spans: Nodes::FillFace::PERSPECTIVE_NONE,
                                 width: 256, height: 256, levels: levels_of(request), box: BOX)
                      .map { |triangle| fogged_triangle(request, number, triangle.corners) }
          end

          def fogged_triangle(request, number, corners)
            pixels = request.pictures[number].last
            color = pixels.getbyte(0) | (pixels.getbyte(1) << 8)
            SentTriangle.new(picture: number, corners: @fog.mixed(corners, color, request.line.fog[2]))
          end

          def fog_reach(request, bits) = @fog.reach(request.line.fog[0], request.line.fog[1], bits)

          # The corners a slower face is cut to, as the corner list holds them ([x, y, u, v, w,
          # light], x and y in sixteenths of a pixel), or none for a face seen from behind.
          def clipped_corners(view, face, corners, lights, bits)
            # Each corner's place on its picture and its light, the three a cut steps alike.
            held = face.corners.zip(lights).map { |(_, u, v), light| [u, v, light] }
            if corners.none?(&:mark)
              return [] unless front?(view, corners)

              return corners.zip(held).map do |corner, (u, v, light)|
                [corner.x * 16, corner.y * 16, u, v, nearness_of(view, corner.depth, bits), light]
              end
            end

            list = cut_at_near(view, corners, held, bits)
            view.both_sides == 1 || polygon_area(list).positive? ? list : []
          end

          def nearness_of(view, depth, bits)
            # Into fog, the loop's corners carry their depths, for their amounts.
            return (view.fogged == 1 ? depth : 0) if view.perspective == Nodes::FillFace::PERSPECTIVE_NONE

            self.class.nearness(depth, bits)
          end

          def cut_at_near(view, corners, held, bits)
            near = self.class.near_depth(view.near, bits)
            (0...PlaceDrawing::CORNERS).flat_map do |k|
              after = (k + 1) % PlaceDrawing::CORNERS
              here = corners[k].behind? ? [] : [screen_corner(view, corners[k], held[k], bits)]
              next here if corners[k].behind? == corners[after].behind?

              front, back = corners[k].behind? ? [after, k] : [k, after]
              ends = [corners[front].turned, corners[back].turned]
              here + [cut_corner(view, *ends, held[front], held[back], near, bits)]
            end
          end

          def screen_corner(view, corner, held, bits)
            x, y = corner.mark ? screen_position(view, *corner.turned) : [corner.x * 16, corner.y * 16]
            u, v, light = held
            [x, y, u, v, nearness_of(view, corner.turned[2], bits), light]
          end

          # The corner where the edge from a corner in front to one behind crosses the near limit.
          def cut_corner(view, front, back, front_held, back_held, near, bits)
            share = Int32.div_fix(Int32.sub(near, front[2]), Int32.sub(back[2], front[2]), 16)
            between = ->(from, to) { Int32.add(from, Int32.mul_fix(Int32.sub(to, from), share, 16)) }
            x, y = screen_position(view, between.call(front[0], back[0]), between.call(front[1], back[1]), near)
            u, v, light = front_held.zip(back_held).map { |from, to| between.call(from, to) }
            [x, y, u, v, nearness_of(view, near, bits), light]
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

          # The shape's points turned by the chip for +viewer+ (Turned).
          def turn_points(request, viewer)
            view = request.view
            bits = self.class.point_bits(request.points, near: view.near, focal: view.focal)
            middle = self.class.middle_of(request.points)
            chip = configured_gte(view, viewer, middle, bits)
            near = self.class.near_depth(view.near, bits)
            vectors = packed(request.points, middle, bits)
            turned = vectors.map { |vector| turn_point(chip, vector, near) }
            Turned.new(bits: bits, vectors: vectors, points: turned)
          end

          # +points+ measured from +middle+ with +bits+ fraction bits, as the chip takes them.
          def packed(points, middle, bits)
            points.each_slice(PlaceDrawing::POINT_STRIDE).map do |point|
              point.zip(middle).map { |at, mid| self.class.rounded(at - mid, bits) }
            end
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
