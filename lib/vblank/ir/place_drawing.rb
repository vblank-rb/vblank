# frozen_string_literal: true

module VBlank
  module IR
    # How a place made of flat faces is drawn, written once as statements every target runs
    # (see Nodes::DrawPlace). A place is points in space and faces that join three or four of
    # them, and drawing it as a viewer sees it is, for each face:
    #
    #   - TURN each corner's point to the viewer. Take the viewer's spot away from the point, and
    #     measure what is left along the viewer's three arrows (right, up and ahead). That gives
    #     how far the point is to the viewer's right, above them and in front of them.
    #   - CUT the face at the near limit. A corner nearer than that is left out, and where an
    #     edge crosses the limit a new corner is made on it, so a face beside the viewer is drawn
    #     as far as the limit rather than not at all. A face of four corners comes out with up to
    #     five (eight at most, which is the corner list's room).
    #   - PROJECT each corner onto the screen. A point twice as far ahead looks half as far from
    #     the middle of the view, so how far right it lands is how far right it is divided by how
    #     far ahead it is, made bigger by how wide an angle the view shows.
    #   - Pass over the face when the corners it was cut to lie wholly past one edge of its window
    #     (see OUTCODE_EDGES).
    #   - SKIP the face when it is seen from behind (unless the place is drawn from both sides):
    #     its corners then go round the other way on the screen.
    #   - FILL it with its picture (Nodes::FillFace).
    #
    # A game that works out for itself which faces it can see (a game of rooms, seeing the next
    # room only through a doorway) hands the drawing a list of faces and a window to hold them to,
    # and asks where a doorway's corners land through the spot routine: the same turn and the same
    # projection as a corner's, so the window it builds fits the faces drawn to the pixel.
    #
    # Why these are statements and not a routine of each target's own. Every target that works
    # the sums out itself runs these same statements, so every one of them turns, cuts and
    # projects each point to the same bits, and only the fill is written again for each. Every
    # number is a fraction with sixteen bits, as a game's fractions are, and every product and
    # quotient goes through Int32.mul_fix and Int32.div_fix, where the rounding is settled.
    #
    # Why nothing overflows. A point and the viewer each stay within FURTHEST of the middle of
    # the place, so a point is at most twice that from the viewer along each of the three
    # arrows, and how far it is along any one arrow is never more than its whole distance,
    # under the most a fraction holds. A corner can still land far off the screen, so where one
    # lands is held to LANDING_LIMIT pixels either side of the screen's corner, which keeps the
    # fill's sums inside a number: a face reaching past that is drawn bent.
    class PlaceDrawing
      # A place's faces table keeps, for each face, the number of its picture slot and then,
      # for each of its four corners, the number of its point, where it falls on the picture
      # (u, v) and its light. A face of three corners gives its third twice.
      FACE_SLOT = 0
      CORNERS = 4

      # What is kept of each corner once turned: its point, where it is, its place on the
      # picture and its light.
      TURNED_FIELDS = %i[p x y z u v light].freeze
      CORNER_FIELDS = 4
      FACE_STRIDE = 1 + (CORNERS * CORNER_FIELDS)
      # ...and its points table three numbers a point: x, y, z.
      POINT_STRIDE = 3

      # How far a point or the viewer may be from the middle of the place, either way, along
      # each of the three arrows (see why nothing overflows).
      FURTHEST = 8_191

      # How much finer than a pixel a corner's place on the screen is kept: sixteenths.
      SUBPIXEL = 16
      LANDING_LIMIT = 2048 * SUBPIXEL

      # The viewer's twelve numbers, in the order a viewer keeps them: its spot, then its right,
      # up and ahead arrows.
      VIEWER_PARTS = %i[x y z right_x right_y right_z up_x up_y up_z ahead_x ahead_y ahead_z].freeze

      # What the routine is told about the view before each drawing (see View).
      VIEW_PARTS = %i[left top right bottom middle_x middle_y focal near both_sides perspective lit fogged].freeze

      # The edges a face is held to, in the order a window gives them.
      CLIP_EDGES = %i[left top right bottom].freeze

      # What the routine is told about the view: its edges in whole pixels, its middle in
      # sixteenths of one, how far a point one whole to the side at one whole ahead lands from the
      # middle (+focal+, sixteenths), the near limit (a fraction with sixteen bits), 1 when a face
      # is drawn from behind as well, how far apart a row's pictures are put in perspective
      # (Nodes::FillFace::PERSPECTIVE_SPANS), 1 when the place is drawn lit by its shading, and in
      # a game with fog 1 when the place is drawn fading into it (nil in a game with none).
      View = Data.define(*VIEW_PARTS) do
        # The view over the screen area +left+, +top+, +width+, +height+, +degrees+ across.
        def self.over(left, top, width, height, degrees:, near:, both_sides:, perspective: :none, lit: false, fogged: nil)
          focal = ((width / 2.0) / Math.tan(degrees * Math::PI / 360) * SUBPIXEL).round
          new(left: left, top: top, right: left + width, bottom: top + height,
              middle_x: ((left * 2) + width) * SUBPIXEL / 2, middle_y: ((top * 2) + height) * SUBPIXEL / 2,
              focal: focal, near: near, both_sides: both_sides ? 1 : 0,
              perspective: Nodes::FillFace::PERSPECTIVE_SPANS.fetch(perspective), lit: lit ? 1 : 0,
              fogged: ({ true => 1, false => 0 }.fetch(fogged) unless fogged.nil?))
        end
      end

      # One `draw_place` as its line runs, handed to a console's own way of drawing places
      # (Backends::Reference#draw_places_with), with every value the framework's statements would
      # read worked out:
      #
      #   +line+          the line's Nodes::DrawPlace: the place's name and what the line set for good
      #   +view+          the View
      #   +viewer+        where the viewer stands and which way it faces, a Stance of numbers
      #   +stance+        where the game puts the shape, a Stance of numbers (+arrows+ nil where the
      #                   shape faces as declared), or nil
      #   +clip+          the rectangle faces are held to, [left, top, right, bottom]: the view's own,
      #                   or the line's window held inside it
      #   +points+        the points table, three numbers a point
      #   +faces+         the faces table, FACE_STRIDE numbers a face
      #   +face_list+     the numbers of the faces to draw, in order, or nil for all of them
      #   +faces_used+    how many faces a place read from a data pack has, or nil
      #   +slots+         how far along +pictures+ each slot's picture is from the slot's own
      #   +point_lights+  the light the game adds to each point, or nil
      #   +pictures+      [bitmap, pixels] for each of the place's pictures, in order
      #   +shading+       the shading a lit drawing fills with (Nodes::Shading), or nil
      Request = Data.define(:line, :view, :viewer, :stance, :clip, :points, :faces, :face_list, :faces_used, :slots,
                            :point_lights, :pictures, :shading)

      # The lists a drawing reads in place of its place's picture slots and point lights, by name;
      # nil where it reads the place's own.
      Held = Data.define(:slots, :point_lights, :faces)

      # The name of +part+ of place +place+ (a table, a list, a variable or a routine).
      # The lit copy of a place with no shading (DSL::RelitPlace) has the same points, so it has no
      # table of them, and no list of corners, of its own: its names for them are the place's.
      def self.name_of(place, part)
        place = place.to_s.delete_suffix(Messages::MadeNames::LIT_PLACE_END) if PARTS_SHARED_WITH_LIT_COPY.include?(part)
        Messages::MadeNames.make(:place_part, place: place, part: part)
      end

      # The table of a place's points, and the list the corners of one face are in while it is
      # filled. The lists a drawing keeps about each point (.seen, .codes) are not shared, though
      # the points are: a point's entry is marked with the count of the drawings of one copy, and
      # one face's four marks are tested at once on the rule that none is past that count.
      PARTS_SHARED_WITH_LIT_COPY = %i[points corners].freeze

      # The routines a turned shape's sums are worked in: the one that moves the viewer into the
      # shape's arrows (#stance_statements), and the one that sets the light of its sides
      # (IR::ShapeLight#slot_statements). A lowering can work either its own way (OWN_WAYS),
      # leaving the same numbers.
      def self.stance_routine_of(place) = name_of(place, :stance)
      def self.light_sides_routine_of(place) = name_of(place, :light_sides)

      # The lowerings that work those sums their own way, each routine => the lowering's name =>
      # why. A test holds them to this list.
      OWN_WAYS = Ractor.make_shareable(
        {
          stance: {
            "PS1" => "Written for the processor (PS1::Lowering::PlaceTurning), the numbers of the shape's arrows " \
                     "held in registers. The shared statements load both numbers of every product from main " \
                     "RAM, and take nearly twice the cycles. The maths chip takes fewer still, but it takes " \
                     "16-bit numbers and rounds a sum of products, and the view test, the sort and " \
                     "screen_spot read these numbers, which match the interpreter's to the bit."
          },
          light_sides: {
            "PS1" => "Written for the processor (PS1::Lowering::PlaceTurning), each side's sum, or under a " \
                     "shading each way's, worked by the maths chip and the numbers held in registers. The " \
                     "shared statements load every number of every side from main RAM and check each index, " \
                     "and lighting a shape then takes several times the cycles."
          }
        }
      )

      # +place+ is the place's name, +faces+ and +points+ how many it has, and +pictures+ the
      # pictures it can show, in order: a face's slot holds how far its picture is along these
      # from the slot's own.
      #
      # +shading+ is the shading a lit drawing of the place fills its faces with (nil for a place
      # never lit), and +point_lights+ the list of light the game adds to each point as it runs
      # (nil for none). +corners_in_a_loop+ means a face's corners are worked in a loop rather than written
      # out four times (#face_loop_statements). +outcode_test+ means the drawing passes over a face wholly
      # outside its window itself (OUTCODE_EDGES); false where the target's fill does that already.
      # +fill_by_row_middles+ means a face drawn whole whose corners cross no row's middle is passed over before
      # its corners are handed on (#whole_face_statements): true where the fill draws a row only where
      # an edge crosses its middle, as the interpreter's does.
      #
      # A place read from a file as the game starts (Builder::PackPlaces): +faces+ and +points+ are
      # then the most it can have, and +faces_used+ names the table whose one entry is how many of
      # its faces are drawn, held to 0 to +faces+ as each drawing starts. Its numbers are the
      # player's, so +numbers_held+ holds each point number and picture slot a face names to those the
      # place has as it is read: a wrong number draws a wrong face, never stops the game.
      #
      # +keep+ names a routine each face is handed to instead of being filled, for a shape drawn in
      # a run (IR::PlaceRun). +held+ (a Held) names the lists such a shape's drawing reads in place
      # of the slots and the lights, copies taken at its line. A drawing with either has its own
      # drawing and face routines and shares the rest.
      #
      # +fog+ is [from, to, color] in a game with fog (IR::Fog), which a drawing whose view is
      # fogged fills its faces with.
      def initialize(place, faces:, points:, pictures:, shading: nil, point_lights: nil, corners_in_a_loop: false,
                     outcode_test: true, fill_by_row_middles: false, faces_used: nil, numbers_held: false, keep: nil,
                     held: nil, fog: nil)
        @fog = fog
        @place = place
        @faces = faces
        @points = points
        @faces_used = faces_used
        @numbers_held = numbers_held
        @pictures = pictures
        @shading = shading
        @point_lights = point_lights
        @corners_in_a_loop = corners_in_a_loop
        @outcode_test = outcode_test
        @fill_by_row_middles = fill_by_row_middles
        @keep = keep
        @held = held
      end

      # The name of the place drawn.
      attr_reader :place

      def routine = name(:"draw#{"_kept" if @keep}#{"_held" if @held}")
      def face_routine = name(:"face_drawing#{"_kept" if @keep}#{"_held" if @held}")
      def keep_routine = name(:keeping)
      def corner_routine = name(:corner)
      def point_routine = name(:point_turning)
      def spot_routine = name(:spot)
      def count_routine = name(:counting)
      def handover_routine(number) = name(:"handover_#{number}")
      def points_table = name(:points)
      def faces_table = name(:faces)
      def slots_list = @held&.slots || name(:slots)
      def corners_list = name(:corners)
      def seen_list = name(:seen)
      def codes_list = name(:codes)

      # What a drawing keeps of each point it has met, so that the faces sharing a point turn it
      # once between them, not once each. A point of a closed shape is a corner of three faces or
      # more, and turning it is most of what a face costs before it is filled.
      #
      # The seen list keeps, for each point, SEEN_STRIDE numbers: where it is to the viewer's right,
      # above and ahead, and where it lands on the screen across and down and one over how far ahead
      # it is (written only when it is in front of the near limit, the only time anything reads
      # them). One over how far ahead is worked out only for a drawing in perspective, the only one
      # that reads it. Where the corners are worked in a loop, a point turned for any other holds
      # nought there, which no point in front can have, and the first drawing in perspective to read it
      # works it out then (#nearness_filled); written out four times, whether the drawing is in
      # perspective is one of TURN_PARTS instead, which costs no test a corner. The codes list keeps, for
      # each point, the number of the drawing that last turned it, its stamp, above the point's code
      # (STAMP_SHIFT; see point codes): a drawing counts one on (the drawing variable) when it sees the
      # place differently from the last (see TURN_PARTS), so a point whose stamp is not the count is
      # turned afresh. One list for both, so a face reads one number a corner to learn both.
      # Both start full of nought and the count starts at one, so nothing is read before it is
      # written; the count is not part of the game's state that `start_over` puts back, and the
      # lists are, which only ever makes a stamp stale. A count past what the bits above the code
      # hold never matches a stamp again, so every point is turned afresh from then on: slower, never
      # wrong.
      SEEN_STRIDE = 6
      SEEN_AHEAD = 2
      SEEN_ACROSS = 3
      SEEN_DOWN = 4
      SEEN_NEARNESS = 5
      STAMP_SHIFT = 6

      # Is the point whose number is +number+ (a value) not yet turned by the drawing counted now?
      def stale_point_condition(number)
        Build.binop(:!=, Build.shift_right(Build.list_get(codes_list, number), STAMP_SHIFT), var(:drawing))
      end

      # What a point's turn is worked out from: the viewer, and the parts of the view the point routine
      # reads (the near limit, the view's middle and how wide it is). A drawing that sees the place from
      # the same viewer through the same view as the last one to move the count on turns every point
      # the same, so it does not move the count on, and the points that one turned are read again rather
      # than turned afresh. A game of rooms draws each room with a call of its own, its doorways' corners
      # shared with the rooms either side, and asks where they land (`screen_spot`) before it draws, so
      # most points are turned once a frame, not once for each room and once more for the asking.
      # The window is not among them: it holds where faces are filled, not where points land.
      #
      # The near limit need not match. Where a point lands does not depend on it; only whether the point
      # routine writes that down does (a point in front of the limit). So points turned with a nearer
      # limit than a drawing's hold everything that drawing reads, and only a drawing whose limit is
      # nearer than the one the points were turned with moves the count on for it. A game that asks
      # where points land with a limit of its own, nearer than its drawings', still turns each once.
      #
      # The view's edges are among them because each point's code is worked out against them (see
      # point codes).
      TURN_VIEW_PARTS = %i[near middle_x middle_y focal left top right bottom].freeze
      TURN_PARTS = [*VIEWER_PARTS, *TURN_VIEW_PARTS, :in_perspective].freeze

      MATCHED_TURN_PARTS = (TURN_PARTS - %i[near in_perspective]).freeze

      # The parts this drawing keeps of the last drawing to move the count on: whether it was in
      # perspective only where the points' nearness is not worked out as it is first read (see
      # SEEN_STRIDE).
      def turn_parts = @corners_in_a_loop ? TURN_PARTS - [:in_perspective] : TURN_PARTS

      # The perspective `screen_spot` asks for, which fills no face. Where the nearness is worked out as
      # the point routine turns a point, a question asks for it, so the drawings in perspective that
      # follow read the points it turned; where it is worked out as it is first read, none. It is
      # the drawings' default, so a question and a drawing that names no perspective share their view.
      def spot_perspective = @corners_in_a_loop ? :none : Nodes::FillFace::DEFAULT_PERSPECTIVE

      # The variable the routine reads the viewer's +part+ from.
      def viewer_var(part) = name(:"viewer_#{part}")

      # A shape drawn where the game puts it, facing the way the game asks (`draw_place ...,
      # at:, facing:`): one shape, a robot, drawn several times a pass, each where it is now. The
      # stance is a spot and three arrows, kept as a viewer's are (VIEWER_PARTS), the shape's own
      # right, up and ahead as they lie in the place.
      #
      # The points are not moved. The VIEWER is, into the shape's own arrows: where the viewer stands
      # measured from the shape's spot along the shape's arrows, and each of the viewer's arrows
      # measured along them too. A point measured from that viewer along those arrows lands where
      # the point moved into the place would land measured from the real viewer, because measuring
      # along three square arrows of length one and measuring back is no change at all. The old
      # first-person games of moving models drew them the same way: the viewer handed to the model's
      # frame once, eighteen products a drawing, and not one more for each point.
      #
      # So the point routine, the cut, the projection and the fill are the fixed place's own, and
      # the points the drawing turns are stamped as seen by a viewer that differs from one stance to
      # the next (TURN_PARTS): a second robot never reads the points the first one turned.
      #
      # The stance's arrows are taken as given, as `eye.face` takes them. Arrows that are not
      # square and of length one draw the shape bent, the same bent on every lowering.
      AXES = %i[x y z].freeze
      ARROWS = %i[right up ahead].freeze

      # Where a shape stands and which way it faces, as the game gave them: +spot+ three fraction
      # nodes (x, y, z), and +arrows+ three of three (right, up, ahead), or nil for a shape that faces
      # as the place was declared.
      Stance = Data.define(:spot, :arrows) do
        def turned? = !arrows.nil?

        # Each part of the stance (VIEWER_PARTS) with its node: the spot, then the arrows'.
        def parts
          spot_parts = AXES.zip(spot)
          return spot_parts unless turned?

          spot_parts + ARROWS.zip(arrows).flat_map { |arrow, numbers| AXES.map { |axis| :"#{arrow}_#{axis}" }.zip(numbers) }
        end
      end

      # The variables the stance routine keeps its work in: where the viewer stands from the stance's
      # spot, and one of the viewer's arrows measured along the stance's while the arrow is still read.
      VIEWER_FROM_STANCE_VARS = %i[dx dy dz].freeze
      MEASURED_ARROW_VARS = %i[at_x at_y at_z].freeze

      def stance_var(part) = name(:"stance_#{part}")

      def stance_routine = name(:stance)

      # A shape wholly out of view is passed over whole. A game draws its robots round the player,
      # and at any moment most of them are behind the viewer or beside the view, where every one of
      # their points would be turned and every face found out of view, one by one, to draw nothing.
      # So a shape drawn at a spot is first tested as a ball holding all its points (Reach): its
      # middle turned to the viewer as a point is, then held against the near limit and the four
      # planes through the viewer and the view's edges. A ball wholly behind the near limit, or
      # wholly past one of those planes, holds no point that lands in view, and no corner the cut
      # makes either (a corner the cut makes lies between two points, so inside the ball). The old
      # first-person games did the same before turning a model's points.
      #
      # The test only ever lets a shape through when in doubt. A plane's test is the ball's middle
      # measured from the plane, against the radius measured the same way. The viewer's arrows are
      # taken as given (a shape drawn where the game puts it), and may not be of length one, so the
      # radius is stretched by each arrow's length, read as its three parts added without their
      # signs, which is never shorter. The planes stand REACH_MARGIN sixteenths of a pixel outside
      # the lines a face is told past by (OUTCODE_EDGES), for the rounding of a point's landing.
      # So a shape it passes over draws nothing, and the picture is the same as drawing it.
      #
      # +middle+ is three fractions with sixteen bits, +radius+ one, holding every point.
      Reach = Data.define(:middle, :radius) do
        # The ball round +points+ (each [x, y, z], fractions with sixteen bits): its middle halfway
        # between the furthest points along each axis, its radius rounded up and a little more, for
        # the rounding in the products that turn the middle.
        def self.around(points)
          middle = 3.times.map { |axis| (points.map { |point| point[axis] }.minmax.sum / 2.0).round }
          furthest = points.map { |point| Math.sqrt(point.zip(middle).sum { |at, mid| (at - mid)**2 }) }.max
          new(middle: middle, radius: furthest.ceil + REACH_SPARE)
        end
      end

      # How much the radius is made bigger than the furthest point, in 65536ths of a whole (the
      # smallest step of a fraction): more than the products that turn the middle can lose.
      REACH_SPARE = 16

      # How far outside each view edge's line the reach test's plane stands, in sixteenths of a pixel.
      REACH_MARGIN = 32

      def in_view_routine = name(:in_view_test)
      def in_view_var = name(:in_view)

      # The variables the reach test keeps its work in: whether the shape is in view, and the
      # radius stretched by each of the viewer's arrows.
      def in_view_variables = [in_view_var, *ARROWS.map { |arrow| name(:"reach_#{arrow}") }]

      # The reach test (a shape wholly out of view is passed over whole): the in-view variable set
      # to 1 when the ball +reach+ may show any of the shape, from the viewer the stance left in the
      # viewer variables and the view handed over.
      def in_view_statements(reach)
        offsets = AXES.each_with_index.map do |axis, k|
          Build.set(name(:"d#{axis}"), Build.binop(:-, reach.middle[k], Build.var_ref(viewer_var(axis))))
        end
        turned = %i[at_x at_y at_z].zip(ARROWS).map { |part, arrow| Build.set(name(part), along(arrow)) }
        stretched = ARROWS.map do |arrow|
          length = AXES.map { |axis| Build.absolute(Build.var_ref(viewer_var(:"#{arrow}_#{axis}"))) }
                       .reduce { |sum, part| Build.binop(:+, sum, part) }
          Build.set(name(:"reach_#{arrow}"), Build.mul_fix(reach.radius, length, 16))
        end
        # The near limit less the radius, rather than the middle plus it: the limit is small, so
        # this cannot pass the most a number holds where the middle is far ahead and the shape big.
        in_front = Build.binop(:>=, var(:at_z), Build.binop(:-, Build.var_ref(view_var(:near)), var(:reach_ahead)))
        within = REACH_PLANE_SIGNS.keys.reverse.reduce(Build.set(in_view_var, 1)) { |inner, side| Build.if_(reach_plane_condition(side), inner) }
        [*offsets, *turned, *stretched, Build.set(in_view_var, 0), Build.if_(in_front, within)]
      end

      # The four planes through the viewer and an edge of the view, each by the edge's side and which
      # way a point past it lies along the viewer's right or up arrow: +1 right or above, -1 left or
      # below.
      REACH_PLANE_SIGNS = { right: 1, left: -1, top: 1, bottom: -1 }.freeze

      # Is some of the ball on the view's side of the plane through the view's +side+ edge? A point
      # lands past the edge when how far along the viewer's right (or up) arrow it is, times the focal
      # length, is more than how far ahead it is times the edge's distance from the view's middle
      # (sixteenths, the margin added). The ball's middle is held to that, less the radius stretched
      # along both arrows.
      def reach_plane_condition(side)
        edge = OUTCODE_EDGES.find { |outcode_edge| outcode_edge.side == side }
        sign = REACH_PLANE_SIGNS.fetch(side)
        part, arrow, middle = edge.axis == :x ? %i[at_x right middle_x] : %i[at_y up middle_y]
        line = Build.binop(:+, Build.binop(:*, Build.var_ref(view_var(side)), SUBPIXEL), edge.sixteenths)
        middle = Build.var_ref(view_var(middle))
        # Rows count down the screen, so the top edge is the one a point above the middle reaches.
        outward = edge.axis == :x ? sign : -sign
        edge_distance = Build.binop(:+, outward.positive? ? Build.binop(:-, line, middle) : Build.binop(:-, middle, line), REACH_MARGIN)
        focal = Build.var_ref(view_var(:focal))
        sideways = Build.mul_fix(var(part), focal, 16)
        sideways = Build.binop(:-, 0, sideways) if sign.negative?
        past = Build.binop(:-, sideways, Build.mul_fix(var(:at_z), edge_distance, 16))
        spread = Build.binop(:+, Build.mul_fix(var(:"reach_#{arrow}"), focal, 16), Build.mul_fix(var(:reach_ahead), edge_distance, 16))
        Build.binop(:<=, past, spread)
      end

      # The stance routine: the viewer, handed over as it is, moved into the shape's own arrows from
      # the stance in the stance variables. A routine of its own, made once for the place, so each
      # drawing of a turned shape costs a call rather than eighteen products written out again.
      def stance_statements
        offsets = VIEWER_FROM_STANCE_VARS.zip(AXES).map do |offset, axis|
          Build.set(name(offset), Build.binop(:-, Build.var_ref(viewer_var(axis)), Build.var_ref(stance_var(axis))))
        end
        from_stance = VIEWER_FROM_STANCE_VARS.map { |offset| var(offset) }
        spot = AXES.zip(ARROWS).map { |axis, arrow| Build.set(viewer_var(axis), dot_with_stance_arrow(from_stance, arrow)) }
        arrows = ARROWS.flat_map do |viewer_arrow|
          parts = AXES.map { |axis| :"#{viewer_arrow}_#{axis}" }
          from = parts.map { |part| Build.var_ref(viewer_var(part)) }
          measured = MEASURED_ARROW_VARS.zip(ARROWS).map do |held, arrow|
            Build.set(name(held), dot_with_stance_arrow(from, arrow))
          end
          measured + parts.zip(MEASURED_ARROW_VARS).map { |part, held| Build.set(viewer_var(part), var(held)) }
        end
        offsets + spot + arrows
      end

      # What a drawing of a shape standing at +stance+ does once the viewer is handed over as it is:
      # for a turned stance, keep it in the stance variables and call the stance routine; for one
      # facing as the place does, move the viewer by the spot alone, three subtractions.
      #
      # The viewer is moved after it is handed over, so the count compares it with the one the points were
      # last turned for (handed over unchanged).
      def stance_handover_statements(stance)
        moved = if stance.turned?
                  stance.parts.map { |part, node| Build.set(stance_var(part), node) } + [Build.call(stance_routine)]
                else
                  AXES.zip(stance.spot).map do |axis, node|
                    Build.set(viewer_var(axis), Build.binop(:-, Build.var_ref(viewer_var(axis)), node))
                  end
                end
        [*moved, handover_changed_statement]
      end

      # Handed over unchanged. Every drawing and every `screen_spot` hands the routines the viewer and the
      # view, and the count then compares what it was handed with what the points were last turned for
      # (TURN_PARTS). A game of rooms asks where many corners land, and draws many rooms, all seen by one
      # viewer through one view between its moves, so most of those comparisons find nothing changed.
      #
      # So the handover compares as it copies: a part of the viewer is written only where it differs from
      # what the last handover left, and the view, whose parts are numbers written in the program, is
      # known by a number of its own (counting from 1 among the views the place is handed), its parts
      # written only when the routines hold another. Either sets the handover-changed variable, and so
      # does a stance, which moves the viewer after it is handed over. Every handover is followed by the
      # count where that variable is set, and by nothing where it is not: then what the routines were
      # handed is what the last count compared and kept, so the count would find nothing to move on for,
      # the near limit and the codes' lines and bits included, which are worked out from the view alone.
      # A handover that writes nothing costs a comparison a part.
      def handover_changed_var = name(:handover_changed)

      # The statement saying the handover changed something, so the count is to run.
      def handover_changed_statement = Build.set(handover_changed_var, 1)

      # The count, called after a handover only when the handover changed something (handed over unchanged).
      def count_statement = Build.if_(Build.var_ref(handover_changed_var), Build.call(count_routine))

      # The viewer whose variables are +sources+ (in VIEWER_PARTS' order) handed over, each part written
      # only where it differs from what the routines hold (handed over unchanged).
      def viewer_handover_statements(sources)
        VIEWER_PARTS.zip(sources).map do |part, source|
          Build.if_(Build.binop(:!=, Build.var_ref(viewer_var(part)), Build.var_ref(source)),
                    Build.copy(viewer_var(part), source), handover_changed_statement)
        end
      end

      # +view+ handed over, numbered +number+ among the place's views: its parts written only when the
      # routines hold another view.
      def view_handover_statements(view, number)
        parts = view.to_h.compact.map { |part, value| Build.set(view_var(part), Build.int(value)) }
        [Build.if_(Build.binop(:!=, var(:view_number), number),
                   Build.set(name(:view_number), number), *parts, handover_changed_statement)]
      end

      # The variable the routine reads the view's +part+ from.
      def view_var(part) = name(:"view_#{part}")

      # The variables holding the rectangle a face is held to: +edge+ is left, top, right or
      # bottom. The view's own edges, unless the game gave a window.
      def clip_var(edge) = name(:"clip_#{edge}")

      # A face wholly past one edge of its window draws nothing, so it is passed over before it is
      # tested for which way it faces or filled: a face beside the view, or behind a doorway's window,
      # is most of the faces of a place seen from inside, and a game of rooms draws each room through
      # the window its doorway makes. Every corner gets an outcode, a bit for each edge it is past
      # (the clipping test of Cohen and Sutherland), and the bits every corner shares mark an edge the
      # whole face is past.
      #
      # The corners tested are the ones the face is cut to at the near limit, each as the cut hands it
      # to the fill (#cut_edge, #corner_statements), so a face reaching behind the viewer is tested on
      # the corners it is drawn with. The test is folded into the cut, which has each corner's place on
      # the screen in hand already: a few comparisons a corner, and no reading of the seen list again.
      # Testing before the cut would spare the cut's copying for a face passed over, but costs every
      # face seen a second reading of its corners, and cannot test a face that crosses the limit.
      #
      # "Past" leaves a little to spare, so that no fill loses a pixel to it, whether it takes a pixel
      # when the face covers its middle (Reference#exec_fill_face) or rounds each corner to the nearest
      # pixel first and takes the pixels between. Each edge has a line, in sixteenths of a pixel,
      # worked out once a drawing (#outside_line_statements):
      #
      #   - LEFT and RIGHT: where a row starts and ends is found along an edge of the face, a hair
      #     either way of where the corners land. A face whose corners are all more than seven
      #     sixteenths left of the window's left edge (or nine past its right) has no pixel inside,
      #     however its corners are rounded.
      #   - TOP: a face ending less than half a pixel into the window's first row does not cover the
      #     row's middle; but a corner exactly half a pixel in rounds to the row's end, so a fill that
      #     rounds takes the row. So a face is past the top only when its lowest corner is less than
      #     half a pixel (eight sixteenths) into the row.
      #   - BOTTOM: a face whose corners are all at or past seven sixteenths above the window's
      #     bottom edge covers no row's middle above it, and none rounds to a row above it.
      #
      # A face kept by the test may still draw nothing; the fill finds that out as before.
      #
      # Each edge: which side of the window it is, the corner's number it is tested on (x or y), its
      # outcode bit (as a shift), its line's offset from the window's side in sixteenths, and the
      # comparison that finds a corner past it.
      OutcodeEdge = Data.define(:side, :axis, :shift, :sixteenths, :past) do
        def bit = 1 << shift
      end
      OUTCODE_EDGES = [OutcodeEdge.new(side: :left, axis: :x, shift: 0, sixteenths: -7, past: :<),
                       OutcodeEdge.new(side: :right, axis: :x, shift: 1, sixteenths: 9, past: :>=),
                       OutcodeEdge.new(side: :top, axis: :y, shift: 2, sixteenths: 8, past: :<),
                       OutcodeEdge.new(side: :bottom, axis: :y, shift: 3, sixteenths: -7, past: :>=)].freeze
      ALL_OUTCODE_BITS = OUTCODE_EDGES.sum(&:bit)

      # The variable holding the line a corner is past +side+ beyond (see OUTCODE_EDGES).
      def outside_line_var(side) = name(:"outside_#{side}")

      # A cut corner's part in the face's outcode: the bits of OUTCODE_EDGES the corner in at_x, at_y
      # (its place on the screen) is past, kept in the outcode variable, which starts a face as
      # ALL_OUTCODE_BITS. Once a corner leaves it nought, nothing a later corner is past can change
      # that, so the comparisons are made only while it is not: a face in view is usually told by its
      # first corner, and its others cost a test each.
      def corner_outcode_statements(across = var(:at_x), down = var(:at_y))
        [Build.if_(var(:outcode), Build.set(name(:outcode), Build.binop(:&, var(:outcode), corner_outcode_bits(across, down))))]
      end

      # The bits of OUTCODE_EDGES the corner at +across+, +down+ (values) is past.
      def corner_outcode_bits(across, down)
        outcode_bits(across, down, ->(side) { Build.var_ref(outside_line_var(side)) })
      end

      # Each edge's line, worked out once a drawing's clip variables are set from +held+, the value
      # each side of the window was set from, by side: a number where the side is one, so a drawing
      # with no window works nothing out, and from the clip variable where the game works it out.
      def outside_line_statements(held)
        return [] unless @outcode_test

        OUTCODE_EDGES.map do |edge|
          side = held.fetch(edge.side)
          line = if side.kind == :int
                   Build.int((side.value * SUBPIXEL) + edge.sixteenths)
                 else
                   Build.binop(:+, Build.binop(:*, Build.var_ref(clip_var(edge.side)), SUBPIXEL), edge.sixteenths)
                 end
          Build.set(outside_line_var(edge.side), line)
        end
      end

      # Point codes: a face wholly out of view is passed over before any of its corners is read. The
      # point routine gives each point it turns a code, kept in the codes list: a bit of OUTCODE_EDGES
      # for each edge of the view its place on the screen is past (the same lines, from the view's own
      # edges rather than a window's), or BEHIND_BIT alone for a point nearer than the near limit it
      # was turned with, which is put on no screen. A face reads its corners' codes before anything
      # else, and a bit all four share means the face draws nothing: all its corners behind the
      # viewer, or all past one edge of the view and so of any window held inside it. The old
      # first-person games did the same (Descent's g3_code_point gives each point its codes as it is
      # turned, and a face whose points' codes share a bit is never clipped or drawn).
      #
      # The codes also show when a face needs no cut: no corner behind, so every corner is a point
      # put on the screen as it is, and the face goes to the fill as its four corners
      # (#whole_face_statements), with none of the cut's tests.
      #
      # Both answers are exact, so the picture is the one the cut and the later test make. A face
      # passed over for edge bits has every corner in front, so it is not cut, and its corners are
      # the points the later test (OUTCODE_EDGES, or the Advance's fill) would find past that edge
      # of the window. But a point's BEHIND_BIT is from the near limit it was turned with, which can
      # be nearer than the drawing's (the near limit need not match): then a point without the bit can
      # still be behind the drawing's limit and be cut. So the count routine sets, for each drawing,
      # which bits pass a face over (rejecting codes) and which send it to the cut (cutting codes):
      # with the limits the same, every bit and BEHIND_BIT; with them different, BEHIND_BIT, and
      # TURNED_BIT, which every code holds, so every face goes to the cut as it did before codes.
      BEHIND_BIT = 1 << OUTCODE_EDGES.length
      TURNED_BIT = BEHIND_BIT << 1

      # The variable holding the line a point is past the view's +side+ beyond.
      def code_line_var(side) = name(:"code_line_#{side}")

      # Each view edge's line for the points' codes, worked out by the count when the view was handed over
      # changed (see point codes).
      def code_line_statements
        OUTCODE_EDGES.map do |edge|
          Build.set(code_line_var(edge.side),
                    Build.binop(:+, Build.binop(:*, Build.var_ref(view_var(edge.side)), SUBPIXEL), edge.sixteenths))
        end
      end

      # The bits that pass a face over and that send it to the cut, worked out as each drawing starts,
      # after the count (see point codes).
      def code_mask_statements
        same_near = Build.if_(Build.binop(:==, Build.var_ref(view_var(:near)), Build.var_ref(turn_var(:near))),
                              Build.set(name(:rejecting_codes), ALL_OUTCODE_BITS | BEHIND_BIT),
                              Build.set(name(:cutting_codes), BEHIND_BIT))
        same_near.else = Build.else_(Build.set(name(:rejecting_codes), BEHIND_BIT),
                                     Build.set(name(:cutting_codes), TURNED_BIT))
        [same_near]
      end

      # The bits of OUTCODE_EDGES the place on the screen +across+, +down+ (values) is past, the edges'
      # lines being +line+'s answer for each side.
      def outcode_bits(across, down, line)
        OUTCODE_EDGES.map do |edge|
          past = Build.binop(edge.past, edge.axis == :x ? across : down, line.call(edge.side))
          edge.shift.zero? ? past : Build.binop(:<<, past, edge.shift)
        end.reduce { |code, bit| Build.binop(:|, code, bit) }
      end

      # The variables the spot routine reads its point from and leaves its answers in.
      def spot_point_var = name(:spot_point)
      def spot_answer_var(part) = name(:"spot_#{part}")

      # Every variable the routines keep their work in, the viewer's and the view's included.
      def variables
        VIEWER_PARTS.map { |part| viewer_var(part) } + view_parts_handed.map { |part| view_var(part) } +
          CLIP_EDGES.map { |edge| clip_var(edge) } + outcode_variables +
          %i[face listed base slot picture point seen_point dx dy dz count along area each next drawing
             at_x at_y at_z at_u at_v at_light spot_point spot_x spot_y spot_behind turn_changed
             land_x land_y code rejecting_codes cutting_codes handover_changed view_number].map { |part| name(part) } +
          OUTCODE_EDGES.map { |edge| code_line_var(edge.side) } +
          turn_parts.map { |part| turn_var(part) } + corner_variables
      end

      # The parts of the view the routines are told: whether the drawing fades into fog only in a
      # game with fog.
      def view_parts_handed = @fog ? VIEW_PARTS : VIEW_PARTS - [:fogged]

      # The variables the test for a face outside its window keeps its work in, where the drawing makes it.
      def outcode_variables
        return [] unless @outcode_test

        OUTCODE_EDGES.map { |edge| outside_line_var(edge.side) } + [name(:outcode)]
      end

      # The variables a face's corners are worked in: four of each kind written out, or the loop's own.
      def corner_variables
        if @corners_in_a_loop
          return %i[corner corner_at other_at corner_point other_point corner_z other_z face_codes face_reach corner_code
                    first_x first_y before_x before_y seen_at corner_slot corner_nearness].map { |part| name(part) }
        end

        [name(:face_codes), *CORNERS.times.flat_map { |k| [*TURNED_FIELDS, *WHOLE_FACE_FIELDS].map { |field| turned_var(field, k) } }]
      end

      # What a corner of a face drawn whole keeps besides TURNED_FIELDS: its point's code, and where
      # it lands on the screen (#whole_face_statements).
      WHOLE_FACE_FIELDS = %i[code screen_x screen_y].freeze

      # The variable counting the drawings, which marks the points each has turned (see SEEN_STRIDE).
      def drawing_var = name(:drawing)

      # The count moved on as a drawing starts, once its viewer and view are handed over, when what a
      # point's turn is worked out from differs from the last drawing's that moved it on (see
      # TURN_PARTS); each part that differs is kept for the next. The count routine's statements, which
      # every drawing of the place, and every `screen_spot`, calls where its handover changed something
      # (#count_statement). The near limit kept is the one the points were turned with, which the point
      # routine reads (see the near limit need not match). Whether the points were turned in perspective,
      # where it is kept, is the same: points turned with their nearness serve a drawing that reads none.
      def drawing_count_statements
        changed = name(:turn_changed)
        kept = %i[near in_perspective] & turn_parts
        [Build.set(handover_changed_var, 0),
         Build.set(changed, 0),
         *MATCHED_TURN_PARTS.map do |part|
           Build.if_(Build.binop(:!=, Build.var_ref(turn_var(part)), turn_part_now(part)),
                     Build.set(changed, 1), Build.set(turn_var(part), turn_part_now(part)))
         end,
         *code_line_statements,
         Build.if_(Build.binop(:<, turn_part_now(:near), Build.var_ref(turn_var(:near))), Build.set(changed, 1)),
         *(kept.include?(:in_perspective) ? [Build.if_(Build.binop(:>, reads_nearness, Build.var_ref(turn_var(:in_perspective))), Build.set(changed, 1))] : []),
         Build.if_(Build.var_ref(changed), Build.add(drawing_var, 1),
                   *kept.map { |part| Build.set(turn_var(part), turn_part_now(part)) }),
         *code_mask_statements]
      end

      # The drawing routine's statements: every face, in the order the place declares them.
      def statements
        [Build.repeat(face_count, name(:face), Build.call(face_routine))]
      end

      # How many faces are drawn: all of them, or for a place read from a file the count it holds.
      def face_count
        return @faces unless @faces_used

        Build.clamped(Build.table_get(@faces_used, 0), 0, @faces)
      end

      # The faces table's entry at +at+ (a value), a place along the face being drawn. The face's
      # number is always one of the place's faces (#statements, #listed_statements), so the entry is
      # always inside the table, and the read says so (Nodes::TableGet).
      def face_entry(at) = Build.table_get(faces_table, at, in_range: true)

      # A point's number read from the faces table at +at+ (a value), held to the place's points
      # where the numbers are the player's.
      def face_point(at)
        number = face_entry(at)
        @numbers_held ? Build.clamped(number, 0, @points - 1) : number
      end

      # The face's picture slot, held to the place's slots where the numbers are the player's.
      def face_slot
        slot = face_entry(face_field(FACE_SLOT))
        @numbers_held ? Build.clamped(slot, 0, @pictures.length - 1) : slot
      end

      # The faces whose numbers list +list+ holds, in its order, drawn where the game puts them; a
      # number that is not one of the place's faces is passed over. The list's length is read
      # once, as the drawing starts.
      def listed_statements(list)
        [Build.repeat(Build.list_len(list), name(:listed),
                      Build.set(face_name, Build.list_get(list, var(:listed))),
                      *one_face_statements)]
      end

      # The variable holding the number of the face being drawn.
      def face_name = name(:face)

      # The face whose number is in the face variable drawn, where the place has one.
      def one_face_statements
        face = var(:face)
        known = Build.binop(:and, Build.binop(:>=, face, 0), Build.binop(:<, face, face_count))
        [Build.if_(known, Build.call(face_routine))]
      end

      # One face's statements, the face whose number is in the face variable: turned, cut,
      # projected, tested and filled.
      #
      # One test for all four stamps. Each corner's point and code are read first, and the four
      # codes put together with AND, which is what tells a face out of view anyway. Every stamp is
      # a count no later than the drawing's own, so the stamps put together are the drawing's only
      # where every one of them is: then no corner is turned afresh, which is most faces, as a
      # point is a corner of up to four. Otherwise each corner is tested and turned in order as
      # before (#coded_corner), and the codes put together again.
      def face_statements
        return face_loop_statements if @corners_in_a_loop

        codes = -> { Array.new(CORNERS) { |k| turned(:code, k) } }
        shared = -> { Build.set(name(:face_codes), codes.call.reduce { |all, code| Build.binop(:&, all, code) }) }
        any = codes.call.reduce { |all, code| Build.binop(:|, all, code) }
        whole_or_cut = Build.if_(Build.binop(:==, Build.binop(:&, any, var(:cutting_codes)), 0), *whole_face_statements)
        whole_or_cut.else = Build.else_(*picture_statements, *CORNERS.times.flat_map { |k| turned_corner(k) },
                                        *cut_and_fill(*CORNERS.times.flat_map { |k| cut_edge(k) }))
        [Build.set(name(:base), Build.binop(:*, var(:face), FACE_STRIDE)),
         *CORNERS.times.flat_map { |k| read_corner_code(k) },
         shared.call,
         Build.if_(Build.binop(:!=, Build.shift_right(var(:face_codes), STAMP_SHIFT), var(:drawing)),
                   *CORNERS.times.flat_map { |k| coded_corner(k) }, shared.call),
         Build.if_(Build.binop(:==, Build.binop(:&, var(:face_codes), var(:rejecting_codes)), 0), whole_or_cut)]
      end

      # Corner +k+'s point and the code the point has now, turned or not.
      def read_corner_code(k)
        [Build.set(turned_var(:p, k), face_point(face_field(1 + (k * CORNER_FIELDS)))),
         Build.set(turned_var(:code, k), Build.list_get(codes_list, turned(:p, k)))]
      end

      # The face's picture found from its slot. Read only once the face is known to be filled or cut,
      # so a face passed over for which way it faces or for crossing no row's middle reads none of it.
      def picture_statements
        [Build.set(name(:slot), face_slot),
         Build.set(name(:picture), Build.binop(:+, var(:slot), Build.list_get(slots_list, var(:slot))))]
      end

      # A face with every corner in front, drawn whole (see point codes): each corner is its point as
      # put on the screen, so it goes in the corner list where the cut would put it, and the face has
      # four corners. The test for which way it faces is the cut face's, written out for four corners:
      # the two parts of the cut face's sum that are measured from the first corner to itself are
      # nought, so leaving them out changes nothing.
      #
      # Where the corners land is read first, and the face tested for which way it faces from those
      # alone, so a face seen from behind is never handed on: half the faces of a closed shape. Where
      # the fill draws a row only where an edge crosses its middle (+fill_by_row_middles+), a face whose corners
      # all lie between the same two rows' middles draws nothing, and is passed over too, before where
      # they land across is read: most faces of a floor reaching far off, each under a row high. Both
      # leave the corner list as the last face drawn left it, which only the fill reads. The face's
      # picture (#picture_statements) is read only for a face handed on.
      #
      # Every corner's numbers are read from the seen list first and then all of them written to the
      # corner list, rather than corner by corner, which on a console that keeps a list's place in a
      # register of its own finds each list's place once rather than once a number.
      def whole_face_statements
        place = ->(k, offset) { Build.int((k * Nodes::FillFace::CORNER_NUMBERS) + offset) }
        seen = ->(k, at) { Build.list_get(seen_list, Build.binop(:+, Build.binop(:*, turned(:p, k), SEEN_STRIDE), at)) }
        read_down = Array.new(CORNERS) { |k| Build.set(turned_var(:screen_y, k), seen.call(k, SEEN_DOWN)) }
        read_across = Array.new(CORNERS) { |k| Build.set(turned_var(:screen_x, k), seen.call(k, SEEN_ACROSS)) }
        nearness = CORNERS.times.map { |k| Build.set(turned_var(:z, k), seen.call(k, SEEN_NEARNESS)) }
        written = CORNERS.times.flat_map do |k|
          first = 1 + (k * CORNER_FIELDS)
          [Build.list_set(corners_list, place.call(k, 0), turned(:screen_x, k)),
           Build.list_set(corners_list, place.call(k, 1), turned(:screen_y, k)),
           Build.list_set(corners_list, place.call(k, 2), face_entry(face_field(first + 1))),
           Build.list_set(corners_list, place.call(k, 3), face_entry(face_field(first + 2))),
           *(@shading ? [Build.list_set(corners_list, place.call(k, 5), corner_light(first + 3, turned(:p, k)))] : [])]
        end
        # A corner's nearness is kept in its z variable, which a face drawn whole has no other use for.
        written_nearness = CORNERS.times.map { |k| Build.list_set(corners_list, place.call(k, 4), turned(:z, k)) }
        handed_on = [*picture_statements, Build.if_(reads_nearness, *nearness), *written,
                     Build.if_(reads_nearness, *written_nearness), Build.set(name(:count), CORNERS)]
        filled = if @outcode_test
                   outcode = CORNERS.times.map { |k| corner_outcode_bits(turned(:screen_x, k), turned(:screen_y, k)) }
                                    .reduce { |all, bits| Build.binop(:&, all, bits) }
                   [*handed_on, Build.if_(Build.binop(:==, outcode, 0), fill_statement)]
                 else
                   [*handed_on, fill_statement]
                 end
        tested = [*whole_face_front_test, Build.if_(seen_from_drawn_side, *filled)]
        return [*read_down, *read_across, *tested] unless @fill_by_row_middles

        # Which rows the face reaches is told from where its corners land down the screen alone, so
        # a face crossing no row's middle is passed over before where they land across is read.
        [*read_down, Build.if_(row_middle_crossed_condition, *read_across, *tested)]
      end

      # Does the face drawn whole cross a row's middle? Not where every corner is between the same two
      # middles: the row whose middle is first at or below a corner, (y + 7) >> 4 in sixteenths, is the
      # same row for all four (Reference#exec_fill_face finds an edge's rows the same way).
      def row_middle_crossed_condition
        row = ->(k) { pixel_of(turned(:screen_y, k)) }
        (1...CORNERS).map { |k| Build.binop(:!=, row.call(k), row.call(0)) }.reduce { |any, other| Build.binop(:or, any, other) }
      end

      # The pixel whose middle is first at or past +sixteenths+ (a value, in sixteenths of a pixel).
      def pixel_of(sixteenths) = Build.shift_right(Build.binop(:+, sixteenths, (SUBPIXEL / 2) - 1), SUBPIXEL.bit_length - 1)

      # #front_test for the four corners of a face drawn whole, read from where they land.
      def whole_face_front_test
        from_first = ->(k, axis) { Build.binop(:-, turned(axis, k), turned(axis, 0)) }
        term = lambda do |each, following|
          Build.binop(:-, Build.mul_fix(from_first.call(each, :screen_x), from_first.call(following, :screen_y), 8),
                      Build.mul_fix(from_first.call(following, :screen_x), from_first.call(each, :screen_y), 8))
        end
        [Build.set(name(:area), Build.binop(:+, term.call(1, 2), term.call(2, 3)))]
      end

      # Corner +k+'s point, whose number #read_corner_code has read, turned the first time this
      # drawing meets it, and its code read again. The point's code is read from the list rather than
      # the corner's own, which an earlier corner naming the same point (a face of three corners
      # gives its third twice) has made stale.
      def coded_corner(k)
        number = turned(:p, k)
        [Build.if_(stale_point_condition(number),
                   Build.set(name(:seen_point), number),
                   Build.call(point_routine)),
         Build.set(turned_var(:code, k), Build.list_get(codes_list, number))]
      end

      # The same face with its corners in a loop, for a console whose processor runs its code from a
      # small cache (Console::Description#code_cache_bytes). Written out four times over, the corners'
      # work is most of a face's code, and a face's code bigger than the cache is fetched from memory
      # again for every face; once, in a loop, it stays in the cache from one face to the next. Each
      # pass of the loop reads its corner from where the turning left it (the seen list) and from the
      # faces table, rather than from variables of its own, so the numbers are the same numbers, worked
      # out by the same sums in the same order: first every corner turned, then every edge cut. The
      # corners' codes are gathered as they are turned, both the bits all four share and the bits any
      # has: a face they mark as drawing nothing is passed over before its picture is read, and one with no
      # corner behind is drawn whole, in a loop of its own (#looped_whole_face), with none of the cut's
      # tests (see point codes).
      def face_loop_statements
        cut = cut_and_fill(Build.repeat(CORNERS, name(:corner), *looped_cut_edge))
        whole_or_cut = Build.if_(Build.binop(:==, Build.binop(:&, var(:face_reach), var(:cutting_codes)), 0), *looped_whole_face)
        whole_or_cut.else = Build.else_(*cut)
        [Build.set(name(:base), Build.binop(:*, var(:face), FACE_STRIDE)),
         Build.set(name(:face_codes), var(:rejecting_codes)),
         Build.set(name(:face_reach), 0),
         Build.set(name(:corner_at), face_field(1)),
         # The corner's code is read once, and again only after the point routine has turned it afresh.
         Build.repeat(CORNERS, name(:corner),
                      Build.set(name(:corner_point), face_point(var(:corner_at))),
                      Build.set(name(:corner_code), Build.list_get(codes_list, var(:corner_point))),
                      Build.if_(Build.binop(:!=, Build.shift_right(var(:corner_code), STAMP_SHIFT), var(:drawing)),
                                Build.set(name(:seen_point), var(:corner_point)),
                                Build.call(point_routine),
                                Build.set(name(:corner_code), Build.list_get(codes_list, var(:corner_point)))),
                      Build.set(name(:face_codes), Build.binop(:&, var(:face_codes), var(:corner_code))),
                      Build.set(name(:face_reach), Build.binop(:|, var(:face_reach), var(:corner_code))),
                      Build.add(name(:corner_at), CORNER_FIELDS)),
         Build.if_(Build.binop(:==, var(:face_codes), 0),
                   Build.set(name(:slot), face_slot),
                   Build.set(name(:picture), Build.binop(:+, var(:slot), Build.list_get(slots_list, var(:slot)))),
                   whole_or_cut)]
      end

      # The loop's face drawn whole, every corner in front (see point codes): each corner its point as put
      # on the screen, put in the corner list where the cut would put it, so the fill is handed the same
      # four corners. Which way it faces is summed as the corners go in, from where they land: each corner
      # from the third on adds the part of #front_test's sum for the edge from the corner before it,
      # measured from the first. The parts #front_test adds for the edge from the first corner and the
      # edge back to it are nought, so the sum is the same.
      #
      # Where the corner's point is in the seen list is worked out once a corner (seen_at), and where it is
      # in the faces table and goes in the corner list moved on a corner at a time (corner_at,
      # corner_slot), rather than each worked out again for every number read or put.
      def looped_whole_face
        seen = ->(at) { Build.list_get(seen_list, Build.binop(:+, var(:seen_at), at)) }
        on_face = ->(offset) { face_entry(Build.binop(:+, var(:corner_at), offset)) }
        corner = ->(offset) { offset.zero? ? var(:corner_slot) : Build.binop(:+, var(:corner_slot), offset) }
        from_first = ->(axis, at) { Build.binop(:-, var(at), var(:"first_#{axis}")) }
        part = Build.binop(:-, Build.mul_fix(from_first.call(:x, :before_x), from_first.call(:y, :at_y), 8),
                           Build.mul_fix(from_first.call(:x, :at_x), from_first.call(:y, :before_y), 8))
        first = Build.if_(Build.binop(:==, var(:count), 0),
                          Build.set(name(:first_x), var(:at_x)), Build.set(name(:first_y), var(:at_y)))
        # A nearness the point was turned without is worked out as the drawing first reads it (see
        # SEEN_STRIDE), and kept.
        nearness_read = Build.if_(Build.binop(:==, var(:corner_nearness), 0),
                                  Build.set(name(:at_z), seen.call(2)),
                                  Build.set(name(:corner_nearness), nearness),
                                  Build.list_set(seen_list, Build.binop(:+, var(:seen_at), SEEN_NEARNESS), var(:corner_nearness)))
        handed_on = [Build.set(name(:area), 0),
                     *(@outcode_test ? [Build.set(name(:outcode), ALL_OUTCODE_BITS)] : []),
                     Build.set(name(:count), 0),
                     Build.set(name(:corner_at), face_field(1)),
                     Build.set(name(:corner_slot), 0),
                     Build.repeat(CORNERS, name(:corner),
                                  Build.set(name(:corner_point), face_point(var(:corner_at))),
                                  Build.set(name(:seen_at), Build.binop(:*, var(:corner_point), SEEN_STRIDE)),
                                  Build.set(name(:at_x), seen.call(SEEN_ACROSS)),
                                  Build.set(name(:at_y), seen.call(SEEN_DOWN)),
                                  Build.list_set(corners_list, corner.call(0), var(:at_x)),
                                  Build.list_set(corners_list, corner.call(1), var(:at_y)),
                                  *(@outcode_test ? corner_outcode_statements : []),
                                  Build.list_set(corners_list, corner.call(2), on_face.call(1)),
                                  Build.list_set(corners_list, corner.call(3), on_face.call(2)),
                                  Build.if_(reads_nearness,
                                            Build.set(name(:corner_nearness), seen.call(SEEN_NEARNESS)),
                                            nearness_read,
                                            Build.list_set(corners_list, corner.call(4), var(:corner_nearness))),
                                  *(@shading ? [Build.list_set(corners_list, corner.call(5), looped_corner_light(var(:corner_at), :corner_point))] : []),
                                  first,
                                  # The first two corners' parts are measured from the first to itself: nought.
                                  Build.if_(Build.binop(:>=, var(:count), 2), Build.set(name(:area), Build.binop(:+, var(:area), part))),
                                  Build.set(name(:before_x), var(:at_x)),
                                  Build.set(name(:before_y), var(:at_y)),
                                  Build.add(name(:count), 1),
                                  Build.add(name(:corner_at), CORNER_FIELDS),
                                  Build.add(name(:corner_slot), Nodes::FillFace::CORNER_NUMBERS))]
        return [*handed_on, fill_when_seen] unless @outcode_test

        [*handed_on, Build.if_(Build.binop(:==, var(:outcode), 0), fill_when_seen)]
      end

      # What follows the turning: the face cut by +cut+, and if three corners or more are left and they
      # are not wholly past one edge of the window (OUTCODE_EDGES), tested for which way it faces and filled.
      def cut_and_fill(*cut)
        test_and_fill = [*front_test, fill_when_seen]
        return [Build.set(name(:count), 0), *cut, Build.if_(Build.binop(:>=, var(:count), 3), *test_and_fill)] unless @outcode_test

        [Build.set(name(:outcode), ALL_OUTCODE_BITS),
         Build.set(name(:count), 0),
         *cut,
         Build.if_(Build.binop(:>=, var(:count), 3), Build.if_(Build.binop(:==, var(:outcode), 0), *test_and_fill))]
      end

      # The edge from the loop's corner to the next, cut at the near limit, as #cut_edge cuts it.
      def looped_cut_edge
        following = Build.binop(:&, Build.binop(:+, var(:corner), 1), CORNERS - 1)
        here = var(:corner_at)
        there = var(:other_at)
        seen = ->(point, at) { Build.list_get(seen_list, Build.binop(:+, Build.binop(:*, var(point), SEEN_STRIDE), at)) }
        z_here = var(:corner_z)
        z_there = var(:other_z)
        in_front_here = Build.binop(:>=, z_here, Build.var_ref(view_var(:near)))
        in_front_there = Build.binop(:>=, z_there, Build.var_ref(view_var(:near)))
        moved = lambda do |from, to|
          Build.binop(:+, from, Build.mul_fix(Build.binop(:-, to, from), var(:along), 16))
        end
        on_face = ->(at, offset) { face_entry(Build.binop(:+, at, offset)) }
        light = ->(at, point) { looped_corner_light(at, point) }
        corner = ->(offset) { Build.binop(:+, Build.binop(:*, var(:count), Nodes::FillFace::CORNER_NUMBERS), offset) }
        [Build.set(name(:corner_at), corner_at(var(:corner))),
         Build.set(name(:other_at), corner_at(following)),
         Build.set(name(:corner_point), face_point(here)),
         Build.set(name(:other_point), face_point(there)),
         Build.set(name(:corner_z), seen.call(:corner_point, 2)),
         Build.set(name(:other_z), seen.call(:other_point, 2)),
         Build.if_(in_front_here,
                   *corner_on_screen_statements(corner, seen.call(:corner_point, SEEN_ACROSS), seen.call(:corner_point, SEEN_DOWN)),
                   Build.list_set(corners_list, corner.call(2), on_face.call(here, 1)),
                   Build.list_set(corners_list, corner.call(3), on_face.call(here, 2)),
                   Build.if_(reads_nearness,
                             nearness_filled(Build.binop(:+, Build.binop(:*, var(:corner_point), SEEN_STRIDE), SEEN_NEARNESS), z_here),
                             Build.list_set(corners_list, corner.call(4), seen.call(:corner_point, SEEN_NEARNESS))),
                   *(@shading ? [Build.list_set(corners_list, corner.call(5), light.call(here, :corner_point))] : []),
                   Build.add(name(:count), 1)),
         Build.if_(Build.binop(:!=, in_front_here, in_front_there),
                   Build.set(name(:along), Build.div_fix(Build.binop(:-, Build.var_ref(view_var(:near)), z_here),
                                                         Build.binop(:-, z_there, z_here), 16)),
                   Build.set(name(:at_x), moved.call(seen.call(:corner_point, 0), seen.call(:other_point, 0))),
                   Build.set(name(:at_y), moved.call(seen.call(:corner_point, 1), seen.call(:other_point, 1))),
                   Build.set(name(:at_u), moved.call(on_face.call(here, 1), on_face.call(there, 1))),
                   Build.set(name(:at_v), moved.call(on_face.call(here, 2), on_face.call(there, 2))),
                   *(@shading ? [Build.set(name(:at_light), moved.call(light.call(here, :corner_point), light.call(there, :other_point)))] : []),
                   Build.set(name(:at_z), Build.var_ref(view_var(:near))),
                   Build.call(corner_routine))]
      end

      # Where in the faces table the face being drawn keeps corner +corner+ (a value): its point's number,
      # then u, v and its light.
      def corner_at(corner) = Build.binop(:+, var(:base), Build.binop(:+, Build.binop(:*, corner, CORNER_FIELDS), 1))

      # #corner_light for the corner whose entry starts at +at+ and whose point's number is in +point+.
      def looped_corner_light(at, point)
        own = face_entry(Build.binop(:+, at, 3))
        lights_list ? Build.binop(:+, own, Build.list_get(lights_list, var(point))) : own
      end

      # Where the point whose number is in the spot's point variable lands, turned and projected
      # as a face's corner is: the pixel whose middle is first at or past it, across and down, and
      # whether it is nearer than the near limit (then both are nought).
      #
      # It turns the point as a drawing does, through the count and the point routine, and leaves it in
      # the seen list stamped: a game of rooms asks where a room's corners land before it draws the room,
      # and the drawing then reads them rather than turning them again.
      def spot_statements
        number = var(:seen_point)
        seen = ->(at) { Build.list_get(seen_list, Build.binop(:+, Build.binop(:*, number, SEEN_STRIDE), at)) }
        [Build.set(name(:seen_point), Build.clamped(Build.var_ref(spot_point_var), 0, @points - 1)),
         count_statement,
         Build.if_(stale_point_condition(number), Build.call(point_routine)),
         Build.set(name(:at_z), seen.call(2)),
         Build.set(spot_answer_var(:x), 0),
         Build.set(spot_answer_var(:y), 0),
         Build.set(spot_answer_var(:behind), 1),
         Build.if_(Build.binop(:>=, var(:at_z), Build.var_ref(view_var(:near))),
                   Build.set(spot_answer_var(:x), pixel_of(seen.call(SEEN_ACROSS))),
                   Build.set(spot_answer_var(:y), pixel_of(seen.call(SEEN_DOWN))),
                   Build.set(spot_answer_var(:behind), 0))]
      end

      # The point routine: the point whose number is in the seen-point variable turned to the
      # viewer, put on the screen when it is in front of the near limit, both kept in the seen list,
      # and the point stamped as seen by this drawing (see SEEN_STRIDE).
      def point_statements
        number = var(:seen_point)
        seen = Build.binop(:*, number, SEEN_STRIDE)
        [Build.set(name(:point), Build.binop(:*, number, POINT_STRIDE)),
         *offsets_from_viewer,
         Build.set(name(:at_x), along(:right)),
         Build.set(name(:at_y), along(:up)),
         Build.set(name(:at_z), along(:ahead)),
         *%i[at_x at_y at_z].each_with_index.map { |part, at| Build.list_set(seen_list, Build.binop(:+, seen, at), var(part)) },
         Build.set(name(:code), TURNED_BIT | BEHIND_BIT),
         Build.if_(Build.binop(:>=, var(:at_z), Build.var_ref(turn_var(:near))),
                   Build.set(name(:land_x), landed(:+, :at_x, :middle_x)),
                   Build.set(name(:land_y), landed(:-, :at_y, :middle_y)),
                   Build.list_set(seen_list, Build.binop(:+, seen, SEEN_ACROSS), var(:land_x)),
                   Build.list_set(seen_list, Build.binop(:+, seen, SEEN_DOWN), var(:land_y)),
                   Build.set(name(:code), Build.binop(:|, point_code_bits, TURNED_BIT)),
                   nearness_or_nought(Build.binop(:+, seen, SEEN_NEARNESS))),
         Build.list_set(codes_list, number, Build.binop(:|, Build.binop(:<<, var(:drawing), STAMP_SHIFT), var(:code)))]
      end

      # The bits of OUTCODE_EDGES the point just put on the screen, at land_x, land_y, is past, against
      # the view's own edges (see point codes).
      def point_code_bits = outcode_bits(var(:land_x), var(:land_y), ->(side) { Build.var_ref(code_line_var(side)) })

      # The nearness of the point just turned into the seen list at +place+: where the corners are worked
      # in a loop, for a drawing in perspective, and nought for any other, meaning not worked out yet;
      # otherwise for points the count turns in perspective (see SEEN_STRIDE).
      def nearness_or_nought(place)
        return Build.if_(Build.var_ref(turn_var(:in_perspective)), Build.list_set(seen_list, place, nearness)) unless @corners_in_a_loop

        kept = Build.if_(reads_nearness, Build.list_set(seen_list, place, nearness))
        kept.else = Build.else_(Build.list_set(seen_list, place, 0))
        kept
      end

      # A drawing in perspective reading the nearness of a corner whose point was turned without it: the
      # nearness worked out from +z+, how far ahead the point is, and kept in the seen list at +place+.
      def nearness_filled(place, z)
        Build.if_(Build.binop(:==, Build.list_get(seen_list, place), 0),
                  Build.set(name(:at_z), z),
                  Build.list_set(seen_list, place, nearness))
      end

      # The corner routine: the corner in at_x, at_y, at_z (turned, at_z at or past the near
      # limit), at_u and at_v put on the screen and added to the corner list.
      def corner_statements
        at = var(:count)
        place = ->(offset) { Build.binop(:+, Build.binop(:*, at, Nodes::FillFace::CORNER_NUMBERS), offset) }
        [*corner_on_screen_statements(place, landed(:+, :at_x, :middle_x), landed(:-, :at_y, :middle_y)),
         Build.list_set(corners_list, place.call(2), var(:at_u)),
         Build.list_set(corners_list, place.call(3), var(:at_v)),
         Build.if_(reads_nearness, Build.list_set(corners_list, place.call(4), nearness)),
         *(@shading ? [Build.list_set(corners_list, place.call(5), var(:at_light))] : []),
         Build.add(name(:count), 1)]
      end

      # One over how far ahead the corner in at_z is, with 26 bits of fraction, which a picture in
      # perspective steps across a face (see Nodes::FillFace). Worked out only for a drawing in
      # perspective, the only one that reads it: a divide a point.
      def nearness = Build.div_fix(1 << 16, var(:at_z), 26)

      # Does the drawing read each corner's nearness? A picture in perspective does, and so does
      # fog.
      def reads_nearness
        in_perspective = Build.binop(:!=, Build.var_ref(view_var(:perspective)), Nodes::FillFace::PERSPECTIVE_NONE)
        @fog ? Build.binop(:or, in_perspective, fogged) : in_perspective
      end

      # Is the drawing fading into fog?
      def fogged = Build.binop(:==, Build.var_ref(view_var(:fogged)), 1)

      # The statements of the routine a face of a run is handed to (#keep_routine): its depth, the
      # average of how far ahead its four points are, then the face kept in +run+ (IR::PlaceRun).
      # +depth_points+ names a table of the four points each face takes its depth from, for a
      # shape with a face lying on another, which takes the depth of the one under it.
      def keep_statements(run, depth_points: nil)
        depth = depth_points ? depth_from_table(run, depth_points) : depth_from_corners(run)
        [*depth, *run.keep_statements(picture: var(:picture), count: var(:count), corners: corners_list)]
      end

      private

      # The list of the light the game adds to each point, or nil.
      def lights_list = @held&.point_lights || @point_lights

      def depth_from_corners(run)
        parts = Array.new(CORNERS) { |k| quarter_ahead(face_point(face_field(1 + (k * CORNER_FIELDS)))) }
        [Build.set(run.depth_name, parts.reduce { |sum, part| Build.binop(:+, sum, part) })]
      end

      # The points of the face under may not be turned for this drawing yet, the face itself passed
      # over or not listed, so each is turned where it has to be.
      def depth_from_table(run, table)
        turned = Array.new(CORNERS) do |k|
          at = Build.binop(:+, Build.binop(:*, var(:face), CORNERS), Build.int(k))
          [Build.set(name(:seen_point), Build.table_get(table, at, in_range: true)),
           Build.if_(stale_point_condition(var(:seen_point)), Build.call(point_routine)),
           Build.add(run.depth_name, quarter_ahead(var(:seen_point)))]
        end
        [Build.set(run.depth_name, 0), *turned.flatten(1)]
      end

      def quarter_ahead(number)
        ahead = Build.list_get(seen_list, Build.binop(:+, Build.binop(:*, number, SEEN_STRIDE), SEEN_AHEAD))
        Build.shift_right(ahead, CORNERS.bit_length - 1)
      end

      def name(part) = self.class.name_of(@place, part)

      def var(part) = Build.var_ref(name(part))

      def turned_var(field, k) = name(:"#{field}#{k}")

      def turned(field, k) = Build.var_ref(turned_var(field, k))

      # A cut corner's place on the screen, +across+ and +down+ (values), put in the corner list where
      # +place+ (the corner's number in the list for an offset) gives, and its bits taken into the face's
      # outcode (#corner_outcode_statements). Where the drawing tests the window, the place is kept in
      # at_x and at_y as it is put in the list, which costs less than reading the list back to test it.
      def corner_on_screen_statements(place, across, down)
        unless @outcode_test
          return [Build.list_set(corners_list, place.call(0), across), Build.list_set(corners_list, place.call(1), down)]
        end

        [Build.set(name(:at_x), across), Build.set(name(:at_y), down),
         Build.list_set(corners_list, place.call(0), var(:at_x)), Build.list_set(corners_list, place.call(1), var(:at_y)),
         *corner_outcode_statements]
      end

      # The variable keeping +part+ of TURN_PARTS as the last drawing to move the count on had it.
      def turn_var(part) = name(:"turn_#{part}")

      # +part+ of TURN_PARTS as this drawing has it.
      def turn_part_now(part)
        return reads_nearness if part == :in_perspective
        return Build.var_ref(view_var(part)) if TURN_VIEW_PARTS.include?(part)

        Build.var_ref(viewer_var(part))
      end

      # How far +numbers+ (three values, along the place's x, y and z) reach along the stance's arrow
      # +arrow+: three products added, as #along measures a point along the viewer's.
      def dot_with_stance_arrow(numbers, arrow)
        numbers.zip(AXES).map do |number, axis|
          Build.mul_fix(number, Build.var_ref(stance_var(:"#{arrow}_#{axis}")), 16)
        end.reduce { |sum, product| Build.binop(:+, sum, product) }
      end

      # The faces table's entry +offset+ along the face being drawn.
      def face_field(offset) = Build.binop(:+, var(:base), offset)

      # Corner +k+ of the face being drawn, turned to the viewer, with where it falls on the
      # picture. Its point was turned (and put on the screen, when it is in front of the near limit)
      # by #coded_corner, only the first time this drawing met it; every face after that sharing the
      # point reads what the first worked out (see SEEN_STRIDE).
      def turned_corner(k)
        first = 1 + (k * CORNER_FIELDS)
        number = turned(:p, k)
        seen = Build.binop(:*, number, SEEN_STRIDE)
        [*%i[x y z].each_with_index.map { |field, at| Build.set(turned_var(field, k), Build.list_get(seen_list, Build.binop(:+, seen, at))) },
         Build.set(turned_var(:u, k), face_entry(face_field(first + 1))),
         Build.set(turned_var(:v, k), face_entry(face_field(first + 2))),
         *(@shading ? [Build.set(turned_var(:light, k), corner_light(first + 3, number))] : [])]
      end

      # A corner's light: the face's own for that corner, and what the game adds to its point as
      # it runs. The fill holds it to the lightest a corner can be.
      def corner_light(field, number)
        own = face_entry(face_field(field))
        lights_list ? Build.binop(:+, own, Build.list_get(lights_list, number)) : own
      end

      # The offset of the point whose place in the points table is in the point variable from the
      # viewer's spot, along x, y and z, into dx, dy and dz.
      def offsets_from_viewer
        %i[dx dy dz].each_with_index.map do |part, axis|
          at = Build.binop(:+, var(:point), axis)
          Build.set(name(part), Build.binop(:-, Build.table_get(points_table, at), Build.var_ref(viewer_var(VIEWER_PARTS[axis]))))
        end
      end

      # How far the point a corner names is along one of the viewer's arrows: its offset from the
      # viewer measured along the arrow, three products added.
      def along(arrow)
        %i[x y z].map do |axis|
          Build.mul_fix(var(:"d#{axis}"), Build.var_ref(viewer_var(:"#{arrow}_#{axis}")), 16)
        end.reduce { |sum, product| Build.binop(:+, sum, product) }
      end

      def in_front(k) = Build.binop(:>=, turned(:z, k), Build.var_ref(view_var(:near)))

      # The edge from corner +k+ to the next, cut at the near limit: corner +k+ itself when it is
      # in front of the limit, and then, when the edge crosses the limit, the corner where it
      # does, worked out along the edge by how far through it the limit is.
      def cut_edge(k)
        other = (k + 1) % CORNERS
        through = Build.div_fix(Build.binop(:-, Build.var_ref(view_var(:near)), turned(:z, k)),
                                Build.binop(:-, turned(:z, other), turned(:z, k)), 16)
        moved = lambda do |field|
          Build.binop(:+, turned(field, k),
                      Build.mul_fix(Build.binop(:-, turned(field, other), turned(field, k)), var(:along), 16))
        end
        seen = Build.binop(:*, turned(:p, k), SEEN_STRIDE)
        corner = ->(offset) { Build.binop(:+, Build.binop(:*, var(:count), Nodes::FillFace::CORNER_NUMBERS), offset) }
        [Build.if_(in_front(k),
                   *corner_on_screen_statements(corner, Build.list_get(seen_list, Build.binop(:+, seen, SEEN_ACROSS)),
                                     Build.list_get(seen_list, Build.binop(:+, seen, SEEN_DOWN))),
                   Build.list_set(corners_list, corner.call(2), turned(:u, k)),
                   Build.list_set(corners_list, corner.call(3), turned(:v, k)),
                   Build.if_(reads_nearness,
                             Build.list_set(corners_list, corner.call(4),
                                            Build.list_get(seen_list, Build.binop(:+, seen, SEEN_NEARNESS)))),
                   *(@shading ? [Build.list_set(corners_list, corner.call(5), turned(:light, k))] : []),
                   Build.add(name(:count), 1)),
         Build.if_(Build.binop(:!=, in_front(k), in_front(other)),
                   Build.set(name(:along), through),
                   *(@shading ? %i[x y u v light] : %i[x y u v]).map { |field| Build.set(name(:"at_#{field}"), moved.call(field)) },
                   Build.set(name(:at_z), Build.var_ref(view_var(:near))),
                   Build.call(corner_routine))]
      end

      # Where a corner lands on the screen, in sixteenths of a pixel: across from the middle by
      # how far right it is over how far ahead, and down from it by how far up (the screen's rows
      # count downward).
      def landed(op, offset, middle)
        ratio = Build.div_fix(var(offset), var(:at_z), 16)
        spot = Build.binop(op, Build.var_ref(view_var(middle)), Build.mul_fix(ratio, Build.var_ref(view_var(:focal)), 16))
        Build.clamped(spot, -LANDING_LIMIT, LANDING_LIMIT)
      end

      # Twice the area the corners on the screen go round, measured from the first corner: more
      # than nothing when they go round clockwise, as a face seen from in front does. Each
      # product is taken down eight bits, so it stays inside a number for any corner the
      # projection lets through.
      def front_test
        corner = lambda do |index, axis|
          Build.list_get(corners_list, Build.binop(:+, Build.binop(:*, index, Nodes::FillFace::CORNER_NUMBERS), axis))
        end
        from_first = ->(index, axis) { Build.binop(:-, corner.call(index, axis), corner.call(0, axis)) }
        each = var(:each)
        following = var(:next)
        [Build.set(name(:area), 0),
         Build.repeat(var(:count), name(:each),
                      Build.set(name(:next), Build.binop(:+, each, 1)),
                      Build.if_(Build.binop(:==, following, var(:count)), Build.set(name(:next), 0)),
                      Build.set(name(:area),
                                Build.binop(:+, var(:area),
                                            Build.binop(:-, Build.mul_fix(from_first.call(each, 0), from_first.call(following, 1), 8),
                                                        Build.mul_fix(from_first.call(following, 0), from_first.call(each, 1), 8)))))]
      end

      # The fill, when the face is seen from in front or the place is drawn from both sides.
      def fill_when_seen = Build.if_(seen_from_drawn_side, fill_statement)

      # Is the face, its area in the area variable, seen from a side the place is drawn from?
      def seen_from_drawn_side
        Build.binop(:or, Build.binop(:>, var(:area), 0), Build.binop(:==, Build.var_ref(view_var(:both_sides)), 1))
      end

      # The fill of the corners in the corner list with the face's picture, or, for a drawing whose
      # faces are kept, the call that keeps it.
      def fill_statement
        return Build.call(@keep) if @keep
        return lit_or_unlit_fill(nil) unless @fog

        fogged_or_not = Build.if_(fogged, lit_or_unlit_fill(@fog))
        fogged_or_not.else = Build.else_(lit_or_unlit_fill(nil))
        fogged_or_not
      end

      # The fill into fog +fog+ (nil for none). A place with a shading is drawn lit unless the
      # drawing asks for it unlit.
      def lit_or_unlit_fill(fog)
        filled = lambda do |shading|
          edges = CLIP_EDGES.map { |edge| Build.var_ref(clip_var(edge)) }
          Build.fill_face(@pictures, var(:picture), corners_list, var(:count), edges,
                          perspective: Build.var_ref(view_var(:perspective)), shading: shading, fog: fog)
        end
        return filled.call(nil) unless @shading

        lit_or_not = Build.if_(Build.binop(:==, Build.var_ref(view_var(:lit)), 1), filled.call(@shading))
        lit_or_not.else = Build.else_(filled.call(nil))
        lit_or_not
      end
    end
  end
end
