# frozen_string_literal: true

require "test_helper"

# A near face in perspective cut into equal pieces in its own space (PS1::NearPieces), by the
# rules in Ruby.
class TestPS1NearPieces < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Reference = VBlank::IR::Backends::Reference
  PlaceDrawing = VBlank::IR::PlaceDrawing

  NearPieces = PS1::NearPieces
  Stance = PlaceDrawing::Stance

  # What a test's `draw_place` asks for, kept instead of drawn.
  class Recorder
    attr_reader :requests

    def initialize = @requests = []
    def takes?(_line) = true
    def draw_place(_screen, request) = @requests << request
  end

  ONE = 1 << 16
  WHITE = Ractor.make_shareable(Array.new(64, 0x7FFF))
  CORNERS_OF_PICTURE = Ractor.make_shareable([[0, 0], [8, 0], [8, 8], [0, 8]])
  CORNERS_OF_PLAIN = Ractor.make_shareable([[0, 0], [1, 0], [1, 1], [0, 1]])
  WHITE_BLOCK = Ractor.make_shareable(Array.new(256, 0x7FFF))
  CORNERS_OF = Ractor.make_shareable({ tile: CORNERS_OF_PICTURE, plain: CORNERS_OF_PLAIN,
                                       block: [[0, 0], [16, 0], [16, 16], [0, 16]] })

  # The corridor example's shape: a ring of four corners every two wholes ahead, with its walls,
  # floor, ceiling and end.
  CORRIDOR_POINTS = Ractor.make_shareable((0..5).flat_map do |ring|
    [[-1.0, 1.0], [1.0, 1.0], [1.0, -1.0], [-1.0, -1.0]].map { |x, y| [x, y, ring * 2.0] }
  end)
  CORRIDOR_FACES = Ractor.make_shareable((0..4).flat_map do |ring|
    n = ring * 4
    f = n + 4
    [[n, f, f + 3, n + 3], [f + 1, n + 1, n + 2, f + 2], [n + 3, f + 3, f + 2, n + 2], [n, n + 1, f + 1, f]]
  end.push([20, 21, 22, 23]).map { |points| { points: points, picture: :block } })

  # A game drawing one place of +points+ and +faces+ (each the numbers of its corners' points, or
  # that with the picture it shows), in +perspective+.
  def self.game(points, faces, perspective: :every_8_pixels)
    listed = listed_faces(faces)
    VBlank.game("NEAR PIECES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: WHITE
      image :block, width: 16, height: 16, data: WHITE_BLOCK
      image :plain, width: 1, height: 1, data: [0x7C00]
      place :shape, points: points, faces: listed
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: perspective
      end
    end
  end

  # The same, its face 0 drawn by one line in +first+ perspective and its face 1 by another in
  # +second+.
  def self.two_line_game(points, faces, first, second)
    listed = listed_faces(faces)
    VBlank.game("NEAR PIECES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :block, width: 16, height: 16, data: WHITE_BLOCK
      place :shape, points: points, faces: listed
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      zeroth = [0]
      oneth = [1]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, faces: zeroth, perspective: first
        draw_place :shape, seen_by: eye, faces: oneth, perspective: second
      end
    end
  end

  # Faces of one plain colour with a shading, face 0 drawn lit by one line and face 1 not by
  # another.
  def self.lit_and_unlit_game(points, faces)
    listed = listed_faces(faces).map { |face| face.merge(light: [1.0, 1.0, 0.5, 0.5]) }
    VBlank.game("NEAR PIECES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :plain, width: 1, height: 1, data: [0x7C00]
      shading :fade, colors: [0x7C00, 0x0000], levels: Array.new(8) { [1, 1] }
      place :shape, points: points, faces: listed, shading: :fade
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      zeroth = [0]
      oneth = [1]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, faces: zeroth
        draw_place :shape, seen_by: eye, faces: oneth, lit: false
      end
    end
  end

  # The same, every face lit by a shading with the light +light+ at its corners.
  def self.lit_game(points, faces, light)
    listed = listed_faces(faces).map { |face| face.merge(light: light) }
    VBlank.game("NEAR PIECES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: WHITE
      image :block, width: 16, height: 16, data: WHITE_BLOCK
      image :plain, width: 1, height: 1, data: [0x7C00]
      shading :fade, colors: [0x7FFF, 0x0000], levels: Array.new(8) { [1, 1] }
      place :shape, points: points, faces: listed, shading: :fade
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye
      end
    end
  end

  def self.listed_faces(faces)
    faces.map do |face|
      corners, picture = face.is_a?(Hash) ? face.values_at(:points, :picture) : [face, :tile]
      { points: corners, picture: picture, on_picture: CORNERS_OF.fetch(picture) }
    end
  end

  # Two floor faces a whole below the eye that share the edge running away from the viewer, the
  # right one's far end nearer than the left's, so their other edges count differently.
  FLOOR = Ractor.make_shareable([[-2.0, -1.0, 6.0], [0.3, -1.0, 6.0], [-0.2, -1.0, 0.6], [-2.0, -1.0, 0.6],
                                 [1.5, -1.0, 2.0], [1.5, -1.0, 0.6]])

  def test_two_faces_count_and_cut_the_edge_they_share_alike
    rules, request = rules_and_request(self.class.game(FLOOR, [[0, 1, 2, 3], [1, 4, 5, 2]]))
    left, right = [0, 1].map { |number| rules.side_counts(request, number) }

    # The left face's right side is the right face's left side.
    assert_equal left[1], right[3]
    assert_operator left[1], :>, 1
    mine, theirs = [rules.piece_points(request, 0).map(&:last), rules.piece_points(request, 1).map(&:first)]

    assert_equal mine.uniq, theirs.uniq
  end

  def test_the_points_of_a_coarser_count_are_every_other_one_of_a_finer
    a, b = [[-1001, 7, 33], [502, -9, 4000]]
    fine = (0..8).map { |j| NearPieces.point_between(a, b, j, 8) }
    coarse = (0..4).map { |j| NearPieces.point_between(a, b, j, 4) }

    assert_equal fine.values_at(0, 2, 4, 6, 8), coarse
    assert_equal fine, (0..8).map { |j| NearPieces.point_between(b, a, j, 8) }.reverse
  end

  # A floor's side running away from the viewer: cut fine where it comes near, not at all far off.
  def test_an_edge_is_cut_finer_the_nearer_it_comes
    points = [[-1.0, -1.0, 2.6], [1.0, -1.0, 2.6], [1.0, -1.0, 0.6], [-1.0, -1.0, 0.6],
              [-1.0, -1.0, 22.0], [1.0, -1.0, 22.0], [1.0, -1.0, 20.0], [-1.0, -1.0, 20.0]]
    rules, request = rules_and_request(self.class.game(points, [[0, 1, 2, 3], [4, 5, 6, 7]]))
    near, far = [0, 1].map { |number| rules.side_counts(request, number) }

    assert_operator near.max, :>, 2
    assert_equal [1, 1, 1, 1], far
  end

  # An edge wholly to one side of the screen cannot be seen nearer than where it comes on to it,
  # so it is counted from there, not from its nearer end.
  def test_an_edge_off_to_one_side_is_not_cut_for_what_cannot_be_seen
    beside = [[20.0, -1.0, 9.0], [22.0, -1.0, 9.0], [22.0, -1.0, 1.0], [20.0, -1.0, 1.0]]
    ahead = beside.map { |x, y, z| [x - 21.0, y, z] }
    counts = [beside, ahead].map do |points|
      rules, request = rules_and_request(self.class.game(points, [[0, 1, 2, 3]]))
      rules.side_counts(request, 0)[3]
    end

    assert_operator counts[0], :<, counts[1]
  end

  # The pieces of a face are sent row by row from its first corner, each as the chip's two halves,
  # and a piece wholly past the window is not sent.
  def test_the_pieces_are_the_face_and_one_past_the_window_is_dropped
    rules, request = rules_and_request(self.class.game(FLOOR, [[0, 1, 2, 3]]))
    all = rules.pieces(request, 0)
    narrow = rules.pieces(request.with(clip: [0, 0, 40, 240]), 0)

    assert_operator all.length, :>, 1
    assert(all.all? { |piece| piece.slow || [0, 2].include?(piece.triangles.length) })
    assert_operator narrow.count { |piece| piece.triangles.empty? }, :>, all.count { |piece| piece.triangles.empty? }
  end

  # The corridor's faces meet edge to edge, and no pixel of the background shows between them as
  # the view turns.
  def test_no_pixel_shows_between_faces_as_the_view_turns
    require File.expand_path("examples/lit_corridor.rb", VBlank.root)
    rules, request = rules_and_request(LitCorridor::GAME, lit: false)
    cracked = [0.0, 1.3, 4.0].product([0, 17, 45, 90]).reject do |ahead, degrees|
      screen = Reference::Framebuffer.new(width: 320, height: 240, fill: 0x001F)
      paint(screen, rules, request, rules.triangles(seen_from(request, ahead, degrees)))
      crack_pixels(screen, 0x001F).zero?
    end

    assert_empty cracked, "a crack from [ahead, degrees turned]"
  end

  # An edge that gets no deeper, like a wall's upright side, is still cut where it comes near, so
  # that the pieces beside it are not long slivers.
  def test_an_edge_that_gets_no_deeper_is_cut_where_it_is_near
    wall = [[1.0, 1.0, 1.0], [1.0, 1.0, 9.0], [1.0, -1.0, 9.0], [1.0, -1.0, 1.0]]
    rules, request = rules_and_request(self.class.game(wall, [[0, 1, 2, 3]]))
    _, far, _, near = rules.side_counts(request, 0)

    assert_operator near, :>, far
    assert_operator near, :>=, 4
  end

  # A part narrower than a texel would have its corners rounded to the texel before, and the
  # picture would step along the edge, so no edge is cut finer than the place's smallest picture
  # has texels. The same for every face of the place, so two faces still count an edge alike.
  def test_no_edge_is_cut_finer_than_a_picture_has_texels
    wall = [[1.0, 1.0, 1.0], [1.0, 1.0, 3.0], [1.0, -1.0, 3.0], [1.0, -1.0, 1.0]]
    rules, request = rules_and_request(self.class.game(wall, [[0, 1, 2, 3]]))

    assert_equal 8, rules.side_counts(request, 0).max
    assert_equal 8, rules.piece_counts(request, 0).max
  end

  # The views the straight lines are measured from: down the corridor at a slant, and most of a
  # whole from a wall. A view half a whole from a wall is left out: there a piece is one texel of
  # the picture, and its corners can name only whole texels, many pixels apart.
  # The last view is the one that shows pieces allowed further from exact than they are now.
  LINE_VIEWS = Ractor.make_shareable(
    [[1.0, 20, 0.0], [0.9, 35, 0.3], [0.0, 0, 0.0], [4.0, 45, -0.5], [7.35, 16, 0.14]]
  )

  # The corridor's mortar lines, and every other straight line of its pictures, are drawn within
  # three pixels of where they belong by every piece the chip turns, down the middle of it. A
  # piece crossing the near limit is left out.
  def test_a_straight_line_of_a_picture_stays_within_three_pixels
    require File.expand_path("examples/lit_corridor.rb", VBlank.root)
    rules, request = rules_and_request(LitCorridor::GAME, lit: false)

    assert_lines_within(3.0, rules, request)
  end

  # A line that works its picture out at every pixel is cut finer, and keeps them within two.
  def test_a_line_worked_out_at_every_pixel_stays_within_two_pixels
    rules, request = rules_and_request(self.class.game(CORRIDOR_POINTS, CORRIDOR_FACES, perspective: :every_pixel))

    assert_lines_within(2.0, rules, request)
  end

  def test_a_line_worked_out_at_every_pixel_cuts_more_pieces
    totals = %i[every_16_pixels every_pixel].map do |perspective|
      rules, request = rules_and_request(self.class.game(CORRIDOR_POINTS, CORRIDOR_FACES, perspective: perspective))
      LINE_VIEWS.sum do |view|
        seen = seen_from(request, *view)
        rules.face_numbers(seen).sum { |number| rules.pieces(seen, number)&.length || 1 }
      end
    end

    assert_operator totals[1], :>, totals[0]
  end

  # Two floor faces that share an edge running away from the viewer, far enough off that the two
  # allowances cut it differently.
  SHORT_FLOOR = Ractor.make_shareable([[-2.0, -1.0, 9.0], [0.3, -1.0, 9.0], [-0.2, -1.0, 5.0], [-2.0, -1.0, 5.0],
                                       [1.5, -1.0, 7.0], [1.5, -1.0, 5.0]])

  # Two lines of one place can ask for different allowances. The finest of them is used for both,
  # so the edge their faces share is counted alike.
  def test_two_lines_of_one_place_in_different_perspective_cut_a_shared_edge_alike
    faces = [[0, 1, 2, 3], [1, 4, 5, 2]].map { |points| { points: points, picture: :block } }
    rules, (first, second) = rules_and_requests(self.class.two_line_game(SHORT_FLOOR, faces,
                                                                         :every_pixel, :every_16_pixels))

    [-6.0, -2.0, 0.0, 1.5, 2.0].each do |ahead|
      mine = rules.side_counts(seen_from(first, ahead, 0), 0)[1]
      theirs = rules.side_counts(seen_from(second, ahead, 0), 1)[3]

      assert_equal mine, theirs, "from #{ahead} ahead"
    end
  end

  # Pieces outside the view are left out before their points are turned, worked out from where
  # the face's corners are to the viewer. Each piece left out that way is one that paints nothing
  # by the rules piece by piece: over the corridor and the two rooms from the views the counts
  # were set by, through the rooms' doorway and over the whole screen.
  def test_no_piece_left_out_before_it_is_turned_would_paint
    require File.expand_path("examples/lit_corridor.rb", VBlank.root)
    require File.expand_path("examples/two_rooms.rb", VBlank.root)
    left_out = corridor_and_room_views.sum do |rules, request|
      painting_pieces_left_out(rules, request)
    end

    assert_operator left_out, :>, 5000, "pieces left out before turning, over the views"
  end

  # The same over faces of every slant and size, in front of the viewer, beside and behind, seen
  # through the whole screen and through small windows in it.
  def test_no_piece_of_a_random_face_left_out_would_paint
    dice = Random.new(19)
    points = []
    faces = (0...60).map do
      corner = Array.new(3) { (dice.rand(-6.0..6.0) * 4).round / 4.0 }
      across, down = Array.new(2) { Array.new(3) { (dice.rand(-4.0..4.0) * 4).round / 4.0 } }
      from = points.length
      points.push(corner, corner.zip(across).map(&:sum), corner.zip(across, down).map(&:sum), corner.zip(down).map(&:sum))
      (from...(from + 4)).to_a
    end
    program = self.class.game(points, faces)
    rules, request = rules_and_request(program)
    windows = [[0, 0, 320, 240], [0, 0, 90, 240], [200, 60, 320, 130], [150, 110, 170, 130]]
    left_out = [[0.0, 0, 0.0], [1.5, 40, 0.5], [-2.0, 130, -1.0], [0.5, 250, 2.0]].product(windows).sum do |view, window|
      painting_pieces_left_out(rules, seen_from(request, *view).with(clip: window))
    end

    assert_operator left_out, :>, 2000, "pieces left out before turning, over the views"
  end

  # A face whose far edge is cut into fewer parts than its middle: the points moved back along
  # that edge reach into the window when the columns they started from do not.
  def test_a_piece_on_an_edge_cut_coarser_than_its_face_is_not_left_out_too_soon
    points = [[0.25, -4.75, 0.5], [4.5, -4.0, -0.25], [2.75, 0.0, -2.5], [-1.5, -0.75, -1.75]]
    rules, request = rules_and_request(self.class.game(points, [[0, 1, 2, 3]]))
    seen = seen_from(request, 2.04, 190, 0.67).with(clip: [164, 141, 278, 227])

    painting_pieces_left_out(rules, seen)

    first, past = rules.shown_columns(seen, 0).fetch(7)

    assert_operator first, :<=, 3
    assert_operator past, :>, 3, "the piece moved back into the window is kept"
  end

  # A face's pieces are flat and do not overlap, so those the processor cuts can be sent after
  # the rest of the face: the loop then keeps its place in the face while it fills them.
  def test_a_faces_cut_pieces_are_sent_after_its_others
    floor = [[2.0, -0.1, -2.0], [-2.0, -0.1, -2.0], [-2.0, -0.1, 6.0], [2.0, -0.1, 6.0]] # near row first
    rules, request = rules_and_request(self.class.game(floor, [[0, 1, 2, 3]]))
    pieces = rules.pieces(request, 0)
    cut, quads = pieces.partition(&:slow)

    painting = pieces.reject { |piece| piece.triangles.empty? }
    assert_operator painting.index(&:slow), :<, painting.rindex { |piece| !piece.slow }, "a cut piece before a quad"
    assert_equal (quads + cut).flat_map(&:triangles), rules.triangles(request)
  end

  # A wall, and a floor that shares its bottom edge, seen from close.
  WALL_AND_FLOOR = Ractor.make_shareable([[1.0, 1.0, 1.0], [1.0, 1.0, 9.0], [1.0, -1.0, 9.0], [1.0, -1.0, 1.0],
                                          [-1.0, -1.0, 9.0], [-1.0, -1.0, 1.0]])
  WALL_FACE = Ractor.make_shareable([0, 1, 2, 3])
  FLOOR_FACE = Ractor.make_shareable({ points: [3, 2, 4, 5], picture: :plain })

  # No face is cut finer than its own picture has texels, so a face of one plain colour, a
  # picture of one texel, leaves the wall beside it cut as it is alone. The edge the two share is
  # counted as the wall counts it, and the plain face is cut no further than that asks.
  def test_a_plain_face_leaves_the_wall_beside_it_cut_as_it_is_alone
    alone_rules, alone = rules_and_request(self.class.game(WALL_AND_FLOOR, [WALL_FACE]))
    rules, request = rules_and_request(self.class.game(WALL_AND_FLOOR, [WALL_FACE, FLOOR_FACE]))

    assert_operator alone_rules.piece_counts(alone, 0).max, :>, 1
    assert_equal alone_rules.side_counts(alone, 0), rules.side_counts(request, 0)
    assert_equal alone_rules.piece_counts(alone, 0), rules.piece_counts(request, 0)

    shared = rules.side_counts(request, 0)[2]

    assert_equal [shared, 1, 1, 1], rules.side_counts(request, 1)
    assert_equal [shared, 1], rules.piece_counts(request, 1)
  end

  # A lit face of one plain colour has colours a cut can put right, so it is cut; a face of the
  # same place drawn with no light by another line cuts the edge they share as it does.
  def test_a_lit_line_and_one_with_no_light_cut_an_edge_their_faces_share_alike
    faces = [WALL_FACE, FLOOR_FACE[:points]].map { |points| { points: points, picture: :plain } }
    rules, (lit, unlit) = rules_and_requests(self.class.lit_and_unlit_game(WALL_AND_FLOOR, faces))
    mine = rules.side_counts(lit, 0)[2]

    assert_operator mine, :>, 1
    assert_equal mine, rules.side_counts(unlit, 1)[0]
  end

  # A lit face of one plain colour has no picture to bend, only its light, which shows far less
  # when it is off: it is cut into fewer parts than the same face with a picture.
  def test_a_lit_plain_face_is_cut_less_than_one_with_a_picture
    picture, plain = %i[block plain].map do |name|
      face = { points: WALL_FACE, picture: name }
      rules, request = rules_and_request(self.class.lit_game(WALL_AND_FLOOR, [face], [1.0, 1.0, 0.5, 0.5]))
      LINE_VIEWS.flat_map { |view| rules.side_counts(seen_from(request, *view), 0) }
    end

    assert(plain.zip(picture).all? { |one, other| one <= other }, "#{plain} #{picture}")
    assert_operator plain.sum, :<, picture.sum
  end

  # An edge a plain face shares with a face with a picture is counted as that picture asks, by both.
  # From three wholes back the plain face alone would count half as many parts.
  def test_a_lit_plain_face_cuts_the_edge_it_shares_with_a_picture_as_the_picture_asks
    wall = { points: WALL_FACE, picture: :block }
    alone_rules, alone = rules_and_request(self.class.lit_game(WALL_AND_FLOOR, [wall], [1.0, 1.0, 0.5, 0.5]))
    rules, request = rules_and_request(
      self.class.lit_game(WALL_AND_FLOOR, [wall, FLOOR_FACE], [1.0, 1.0, 0.5, 0.5])
    )

    [*LINE_VIEWS, [-3.0, 0]].each do |view|
      seen = seen_from(request, *view)
      shared = alone_rules.side_counts(seen_from(alone, *view), 0)[2]

      assert_equal shared, rules.side_counts(seen, 0)[2], "from #{view}"
      assert_equal shared, rules.side_counts(seen, 1)[0], "from #{view}"
    end
  end

  # A piece whose corners' greys are within one step of those the screen shows is drawn flat, in
  # their middle grey. Two pieces side by side then differ by a step at most, as neighbouring
  # pixels of a shaded wall do.
  def test_a_slow_gradient_drawn_in_flat_pieces_shows_no_wider_step_than_a_shaded_one
    rules, request = rules_and_request(self.class.lit_game(WALL_AND_FLOOR, [[1, 0, 3, 2]], [0.55, 0.85, 0.85, 0.55]))
    spreads = LINE_VIEWS.flat_map do |view|
      seen = seen_from(request, *view)

      assert_operator widest_step(seen, rules.triangles(seen)), :<=, 1, "from #{view}"
      piece_grey_spreads(rules.pieces(seen, 0))
    end

    assert_empty spreads.grep(1..4), "pieces shaded within a step"
    assert_operator spreads.count(0), :>, 0
  end

  # A wall lit from 80 of the chip's greys along its top to 84 along its bottom, in one row of
  # pieces: each is drawn flat at 82, halfway.
  def test_a_flat_piece_has_the_middle_grey_of_its_corners
    light = [0.5, 0.5, 0.53125, 0.53125]
    rules, request = rules_and_request(self.class.lit_game(WALL_AND_FLOOR, [[1, 0, 3, 2]], light))
    seen = seen_from(request, -20.0, 0)

    assert_equal 1, rules.piece_counts(seen, 0).last
    assert_equal [82], rules.triangles(seen).flat_map { |triangle| triangle.corners.map(&:last) }.uniq
  end

  # A plain face has no texel a cut could put wrong, so one the chip can draw from its corners
  # is sent as one however near it is, unless it shares an edge with a face that is cut there.
  def test_a_plain_face_is_one_piece_however_near_unless_the_face_beside_it_is_cut
    floor = [[-1.0, -1.0, 9.0], [1.0, -1.0, 9.0], [1.0, -1.0, 1.0], [-1.0, -1.0, 1.0]]
    alone_rules, alone = rules_and_request(self.class.game(floor, [{ points: [0, 1, 2, 3], picture: :plain }]))
    rules, request = rules_and_request(self.class.game(WALL_AND_FLOOR, [WALL_FACE, FLOOR_FACE]))

    assert alone_rules.one_piece?(alone, 0)
    refute rules.one_piece?(request, 1)
  end

  private

  # How far, in screen pixels, the lines of constant u or v of a face's picture are drawn from
  # where they belong, at the worst pixel of +request+'s pieces the chip turns, every other pixel
  # of the screen looked at.
  def worst_line_distance(rules, request)
    fill = PS1::PolygonFill.new
    (0...(request.faces.length / PlaceDrawing::FACE_STRIDE)).map do |number|
      pieces = rules.pieces(request, number) or next 0.0
      face = PS1::PlaceFaces::Face.read(request.faces, number)
      exact = ExactPicture.new(request, face)
      pieces.reject(&:slow).flat_map(&:triangles).map do |sent|
        picture, pixels = request.pictures[sent.picture]
        drawn = Pixels.new
        fill.paint(drawn, sent.corners, [0, 0, 319, 239], picture, pixels)
        drawn.at.select { |x, y| x.even? && y.even? }
             .map { |x, y| exact.line_distance(sent.corners, x, y, picture) }.max || 0.0
      end.max || 0.0
    end.max
  end

  # How far apart the greys at the corners of each piece of +pieces+ the chip turns are.
  def piece_grey_spreads(pieces)
    pieces.reject { |piece| piece.slow || piece.triangles.empty? }.map do |piece|
      greys = piece.triangles.flat_map { |sent| sent.corners.map(&:last) }
      greys.max - greys.min
    end
  end

  # The most levels of red two neighbouring pixels of +triangles+ drawn differ by, pixels left
  # black aside.
  def widest_step(request, triangles)
    screen = Reference::Framebuffer.new(width: 320, height: 240, fill: 0)
    paint(screen, nil, request, triangles)
    levels = (0...screen.height).map { |y| (0...screen.width).map { |x| screen.pixel(x, y) & 0x1F } }
    across = levels.flat_map { |row| row.each_cons(2).to_a }
    down = levels.each_cons(2).flat_map { |upper, lower| upper.zip(lower) }
    (across + down).reject { |pair| pair.include?(0) }.map { |a, b| (a - b).abs }.max || 0
  end

  # The pixels a fill paints.
  class Pixels
    attr_reader :at

    def initialize = @at = []
    def set_pixel(x, y, _color) = @at << [x, y]
  end

  # Where on its picture a face that is a parallelogram truly shows each pixel: the ray through the
  # pixel met with the face's plane.
  class ExactPicture
    def initialize(request, face)
      view = request.view
      @focal = view.focal / 16.0
      @middle = [view.middle_x / 16.0, view.middle_y / 16.0]
      origin, across, _, down = corners_from_viewer(request, face)
      across = across.zip(origin).map { |a, b| a - b }
      down = down.zip(origin).map { |a, b| a - b }
      @for_across = cross(down, origin)
      @for_down = cross(origin, across)
      @over = cross(across, down)
      first, second, _, fourth = face.corners.map { |_, u, v| [u / 65_536.0, v / 65_536.0] }
      @first = first
      @across_texels = second.zip(first).map { |a, b| a - b }
      @down_texels = fourth.zip(first).map { |a, b| a - b }
    end

    # How far from where they belong the chip draws the lines through pixel (x, y) of the triangle
    # with +corners+: its texel's error each way over how fast the true texel changes there.
    def line_distance(corners, x, y, picture)
      drawn = chip_texel(corners, x, y)
      true_here, right, below = [[x, y], [x + 1, y], [x, y + 1]].map { |at| texel(*at) }
      [picture.width, picture.height].each_with_index.map do |size, axis|
        off = drawn[axis] - true_here[axis]
        off -= size * (off / size.to_f).round
        off.abs / Math.hypot(right[axis] - true_here[axis], below[axis] - true_here[axis])
      end.max
    end

    private

    def corners_from_viewer(request, face)
      spot = request.viewer.spot.map { |part| part / 65_536.0 }
      right, up, ahead = request.viewer.arrows.map { |arrow| arrow.map { |part| part / 65_536.0 } }
      face.corners.map do |point, *|
        from = request.points[point * 3, 3].map { |part| part / 65_536.0 }.zip(spot).map { |a, b| a - b }
        [right, up.map(&:-@), ahead].map { |arrow| from.zip(arrow).sum { |a, b| a * b } }
      end
    end

    def texel(x, y)
      ray = [(x - @middle[0]) / @focal, (y - @middle[1]) / @focal, 1.0]
      over, across, down = [@over, @for_across, @for_down].map { |normal| ray.zip(normal).sum { |a, b| a * b } }
      @first.zip(@across_texels, @down_texels).map { |first, a, d| first + (((a * across) + (d * down)) / over) }
    end

    # The chip's texel at (x, y) of a triangle, before it is rounded to a whole one.
    def chip_texel(corners, x, y)
      (x0, y0, u0, v0), (x1, y1, u1, v1), (x2, y2, u2, v2) = corners
      area = ((x1 - x0) * (y2 - y0)) - ((x2 - x0) * (y1 - y0))
      s = (((x - x0) * (y2 - y0)) - ((x2 - x0) * (y - y0))).fdiv(area)
      t = (((x1 - x0) * (y - y0)) - ((x - x0) * (y1 - y0))).fdiv(area)
      [u0 + (s * (u1 - u0)) + (t * (u2 - u0)), v0 + (s * (v1 - v0)) + (t * (v2 - v0))]
    end

    def cross(a, b)
      [(a[1] * b[2]) - (a[2] * b[1]), (a[2] * b[0]) - (a[0] * b[2]), (a[0] * b[1]) - (a[1] * b[0])]
    end
  end

  # The corridor from 24 views and the two rooms' drawings from 15: each with the rules it is
  # asked of.
  def corridor_and_room_views
    corridor_rules, corridor = rules_and_request(LitCorridor::GAME, lit: false)
    program = TwoRooms::GAME.program(console: :ps1)
    recorder = Recorder.new
    Reference.new.draw_places_with(recorder).run(program, frames: 1)
    room_rules = PS1::PlaceFaces.new(program)
    corridors = [0.0, 1.0, 2.5, 4.0, 5.5, 7.0].product([0, 20, 45, 90]).map do |ahead, degrees|
      [corridor_rules, seen_from(corridor, ahead, degrees)]
    end
    rooms = [-1.2, 0.0, 1.2].product([0, 30, 60, 90, 180]).flat_map do |ahead, degrees|
      recorder.requests.map { |request| [room_rules, seen_from(request, ahead, degrees)] }
    end
    corridors + rooms
  end

  # How many pieces of +request+'s faces are left out before turning, each held to paint nothing
  # when it is worked out piece by piece.
  def painting_pieces_left_out(rules, request)
    fill = PS1::PolygonFill.new
    rules.face_numbers(request).sum do |number|
      every = rules.pieces(request, number, dropping: false)
      next 0 if every.nil? || every.empty?

      shown = rules.shown_columns(request, number)
      columns = every.length / shown.length
      every.each_slice(columns).with_index.sum do |row, at|
        first, past = shown[at]
        row.each_with_index.count do |piece, column|
          next false if column >= first && column < past

          piece.triangles.each do |sent|
            picture, pixels = request.pictures[sent.picture]
            drawn = Pixels.new
            left, top, right, bottom = request.clip
            fill.paint(drawn, sent.corners, [left, top, right - 1, bottom - 1], picture, pixels)

            assert_empty drawn.at, "face #{number} row #{at} column #{column} is left out and paints"
          end
          true
        end
      end
    end
  end

  def rules_and_request(game, settings = {})
    rules, requests = rules_and_requests(game, settings)
    [rules, requests.last]
  end

  def rules_and_requests(game, settings = {})
    program = game.program(console: :ps1, settings: settings)
    recorder = Recorder.new
    Reference.new.draw_places_with(recorder).run(program, frames: 1)
    [PS1::PlaceFaces.new(program), recorder.requests]
  end

  def assert_lines_within(pixels, rules, request)
    worst = LINE_VIEWS.map { |view| worst_line_distance(rules, seen_from(request, *view)) }

    assert_operator worst.max, :<=, pixels, "pixels, view by view: #{worst.map { |each| each.round(1) }}"
  end

  # +request+ with its viewer +ahead+ wholes along and +across+ to the right, turned +degrees+ to
  # the right.
  def seen_from(request, ahead, degrees, across = 0.0)
    sine, cosine = [Math.sin(degrees * Math::PI / 180), Math.cos(degrees * Math::PI / 180)]
    arrows = [[cosine, 0, -sine], [0, 1, 0], [sine, 0, cosine]].map { |arrow| arrow.map { |part| (part * ONE).round } }
    request.with(viewer: Stance.new(spot: [(across * ONE).round, 0, (ahead * ONE).round], arrows: arrows))
  end

  def paint(screen, rules, request, triangles)
    area = [0, 0, screen.width - 1, screen.height - 1]
    fill = PS1::PolygonFill.new
    triangles.each do |sent|
      picture, pixels = request.pictures[sent.picture]
      fill.paint(screen, sent.corners, area, picture, pixels)
    end
  end

  # How many pixels of colour +bare+ have something else on both sides of them, left and right or
  # above and below.
  def crack_pixels(screen, bare)
    rows = (0...screen.height).map { |y| (0...screen.width).map { |x| screen.pixel(x, y) != bare } }
    (1...(screen.height - 1)).sum do |y|
      (1...(screen.width - 1)).count do |x|
        !rows[y][x] && ((rows[y][x - 1] && rows[y][x + 1]) || (rows[y - 1][x] && rows[y + 1][x]))
      end
    end
  end
end
