# frozen_string_literal: true

require "test_helper"
require "place_games"

# The rules the PlayStation draws a place's faces by when its maths chip turns the corners
# (PS1::PlaceFaces), worked out in Ruby alone: what the graphics chip is sent for each face, and
# that two faces sharing an edge never leave a gap between them. The corners worked out by hand are
# for the PlayStation's screen, 320 by 240, seen 90 degrees across: a point one whole to the side at
# two wholes ahead lands 80 pixels from the middle.
class TestPS1PlaceFaces < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Reference = VBlank::IR::Backends::Reference
  Stance = VBlank::IR::PlaceDrawing::Stance
  ONE = 1 << 16

  # Keeps what the interpreter hands a console's own way of drawing places.
  class Recorder
    attr_reader :requests

    def initialize = @requests = []
    def takes?(_line) = true
    def draw_place(_screen, request) = @requests << request
  end

  WHITE = Ractor.make_shareable(Array.new(64, 0x7FFF))
  # What the screen holds under the faces of the edge tests, so a pixel they miss shows it.
  UNDER = 0x001F

  # A game drawing one place of +points+ and +faces+ (each the numbers of its corners' points),
  # every face's picture 8 by 8 laid corner to corner unless +on_picture+ says otherwise. With
  # +slot_change+ the game can show another picture in its place, +other_side+ pixels each way.
  # With +light+, a light for each corner, the place has a shading and its faces are lit.
  def self.game(points, faces, picture: PlaceGames::TILE, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]],
                both_sides: false, at: nil, facing: nil, slot_change: false, other_side: 8,
                near: 0.25, perspective: :none, light: nil)
    other = other_side == 8 ? picture : Array.new(other_side * other_side, 0x7FFF)
    listed = faces.map do |corners|
      { points: corners, picture: :tile, on_picture: on_picture.first(corners.length), light: light }.compact
    end
    VBlank.game("PLACE FACES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: picture
      image :other, width: other_side, height: other_side, data: other if slot_change
      shading :fade, colors: [0x7FFF, 0x0000], levels: Array.new(8) { [1, 1] } if light
      place :shape, points: points, faces: listed, pictures: slot_change ? %i[tile other] : [],
                    shading: (:fade if light)
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        change_picture :shape, slot: :tile, to: :other if slot_change && pressed(:start)
        draw_place :shape, seen_by: eye, perspective: perspective, near: near, at: at,
                           facing: facing, both_sides: both_sides
      end
    end
  end

  SQUARE_POINTS = Ractor.make_shareable([[-1.0, 1.0, 2.0], [1.0, 1.0, 2.0], [1.0, -1.0, 2.0], [-1.0, -1.0, 2.0]])

  # The rules for +game+, and what its one drawing asked for.
  def rules_and_request(game)
    program = game.program(console: :ps1)
    recorder = Recorder.new
    Reference.new.draw_places_with(recorder).run(program, frames: 1)
    [PS1::PlaceFaces.new(program), recorder.requests.last]
  end

  def sent(game)
    rules, request = rules_and_request(game)
    rules.triangles(request)
  end

  # +request+ with its viewer moved to +spot+, three numbers of wholes.
  def seen_from(request, spot)
    request.with(viewer: Stance.new(spot: spot.map { |number| (number * ONE).round }, arrows: request.viewer.arrows))
  end

  # ### What the chip is sent

  # The chip draws a face of four corners as two triangles, given its corners in the order 1, 0, 2,
  # 3, so that the two are the halves either side of the diagonal from corner 0 to corner 2.
  def test_a_square_face_is_sent_as_the_chips_two_halves_of_it
    c0, c1, c2, c3 = [[80, 40, 0, 0], [240, 40, 8, 0], [240, 200, 8, 8], [80, 200, 0, 8]]

    assert_equal([[c1, c0, c2], [c0, c2, c3]], sent(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]])).map(&:corners))
  end

  def test_the_square_is_drawn_where_its_corners_land_with_its_picture
    rules, request = rules_and_request(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]]))
    screen = Reference::Framebuffer.new(width: 320, height: 240, fill: UNDER)
    rules.draw_place(screen, request)

    assert_equal PlaceGames.tile(0, 0), screen.pixel(80, 40)
    assert_equal PlaceGames.tile(7, 7), screen.pixel(225, 185)
    assert_equal [UNDER] * 4, [screen.pixel(79, 40), screen.pixel(80, 39), screen.pixel(240, 199), screen.pixel(239, 200)]
  end

  # A face seen from behind is left out, and one drawn from both sides is not.
  def test_a_face_seen_from_behind_is_left_out_unless_both_sides_are_drawn
    assert_empty sent(self.class.game(SQUARE_POINTS, [[3, 2, 1, 0]]))
    assert_equal 2, sent(self.class.game(SQUARE_POINTS, [[3, 2, 1, 0]], both_sides: true)).length
  end

  # A point nearer than the near limit is marked behind it, and one the chip cannot put on a screen,
  # past the 1023 pixels it holds, is marked to be worked out by the processor. Every other is the
  # pixel it lands on.
  def test_a_point_behind_or_past_the_chips_reach_is_marked
    rules, request = rules_and_request(self.class.game([[0.0, 0.0, -1.0], [1.0, 1.0, 2.0], [20.0, 0.0, 1.0], [0.0, 0.0, 0.125]],
                                                       [[0, 1, 2, 3]]))
    behind, plain, far_aside, too_near = rules.kept_points(request)

    assert_equal %i[behind limited behind], [behind.mark, far_aside.mark, too_near.mark]
    assert_equal [nil, 240, 40], [plain.mark, plain.x, plain.y]
  end

  # A face with a corner past the box the chip can draw across is cut to the box, which lies far
  # outside the screen, so no triangle sent is wider or taller than the chip draws.
  def test_a_face_with_a_corner_past_the_box_is_cut_to_the_box
    wall = [[-5.0, 3.0, 1.0], [5.0, 3.0, 1.0], [5.0, -3.0, 1.0], [-5.0, -3.0, 1.0]]
    left, top, right, bottom = PS1::PlaceFaces::BOX
    triangles = sent(self.class.game(wall, [[0, 1, 2, 3]]))

    refute_empty triangles
    triangles.each do |triangle|
      xs, ys = triangle.corners.map { |corner| corner.first(2) }.transpose

      assert_operator xs.min, :>=, left
      assert_operator xs.max, :<=, right
      assert_operator ys.min, :>=, top
      assert_operator ys.max, :<=, bottom
    end
    assert_equal [1023, 511], [right - left, bottom - top]
  end

  # A face with a corner in the middle of one of its sides is a triangle with four corners. Its
  # first half is nothing but that side, which rounds to a sliver either way round, so the face is
  # told front or back by both halves together: it is drawn from wherever the viewer stands, and
  # the same face turned the other way from nowhere.
  def test_a_face_with_a_corner_in_a_side_is_told_front_or_back_by_the_whole_of_it
    a, b, c = [[-1.0, 1.0, 2.0], [1.3, -0.7, 2.5], [-1.0, -1.0, 2.0]]
    middle = a.zip(b).map { |from, to| (from + to) / 2 }
    drawn_from = lambda do |face|
      rules, request = rules_and_request(self.class.game([a, middle, b, c], [face]))
      (0...200).count do |step|
        triangles = rules.triangles(seen_from(request, [step * 0.001, step * 0.0007, 0.0]))
        triangles.any? { |triangle| area(triangle) > 1000 }
      end
    end

    assert_equal 200, drawn_from.call([0, 1, 2, 3])
    assert_equal 0, drawn_from.call([2, 1, 0, 3]), "the face was drawn from behind"
  end

  # A face that is not flat can have one half turned to the viewer and a larger one turned away.
  # It is turned the way the two together are, as the other consoles tell it.
  def test_a_face_that_is_not_flat_and_mostly_turned_away_is_left_out
    warped = [[-1.0, 1.0, 2.0], [1.0, 1.0, 2.0], [1.0, -1.0, 2.0], [4.5, 1.5, 3.0]]

    assert_empty sent(self.class.game(warped, [[0, 1, 2, 3]]))
    assert_equal 2, sent(self.class.game(warped, [[3, 2, 1, 0]])).length
  end

  # A face whose four corners are not in one plane, which a game can declare: sent as its two halves
  # from the front, and left out from behind.
  def test_a_face_that_is_not_flat_is_sent_as_its_two_halves
    warped = [[-1.0, 1.0, 2.0], [1.0, 1.0, 3.0], [1.0, -1.0, 2.0], [-1.0, -1.0, 3.0]]

    assert_equal 2, sent(self.class.game(warped, [[0, 1, 2, 3]])).length
    assert_empty sent(self.class.game(warped, [[3, 2, 1, 0]]))
  end

  # A shape drawn where the game puts it is the shape declared there, pixel for pixel, and one
  # turned to face another way likewise.
  def test_a_shape_put_at_a_spot_is_the_shape_declared_there
    at_origin = SQUARE_POINTS.map { |x, y, _| [x, y, 0.0] }
    declared = sent(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]]))

    assert_equal declared.map(&:corners), sent(self.class.game(at_origin, [[0, 1, 2, 3]], at: [0.0, 0.0, 2.0])).map(&:corners)
    quarter = { right: [0, 1, 0], up: [-1, 0, 0], ahead: [0, 0, 1] }
    turned = sent(self.class.game(at_origin, [[0, 1, 2, 3]], at: [0.0, 0.0, 2.0], facing: quarter))

    assert_equal [[80, 40], [80, 200], [240, 40], [240, 200]], turned.flat_map { |each| each.corners.map { |corner| corner.first(2) } }.uniq.sort
  end

  # ### How big a shape the chip turns
  #
  # A point is packed in sixteen bits a way from its shape's middle, with eight of them a fraction
  # at the fewest, so a point may lie 128 from the middle. The near limit does not change that: a
  # point too near for the chip to divide is marked, and its face goes the slower way. The bits a
  # shape that fits takes are the fewest at which a step in a point is under two pixels at the near
  # limit, so a farther near limit reaches farther from the viewer.

  # A square +across+ wholes wide, its middle ten wholes ahead.
  def wide_square(across)
    half = across / 2.0
    [[-half, 1.0, 10.0], [half, 1.0, 10.0], [half, -1.0, 10.0], [-half, -1.0, 10.0]]
  end

  # Does the chip's loop draw the one line of +game+?
  def taken?(game)
    program = game.program(console: :ps1)
    PS1::PlaceFaces.new(program).takes?(program.walk.find { |node| node.kind == :draw_place })
  end

  def test_a_shape_up_to_256_across_is_turned_by_the_chip
    assert taken?(self.class.game(wide_square(255.0), [[0, 1, 2, 3]]))
    refute taken?(self.class.game(wide_square(258.0), [[0, 1, 2, 3]]))
  end

  def test_a_near_limit_takes_the_same_shapes_however_near
    [0.01, 0.25, 1.0].each do |near|
      assert taken?(self.class.game(wide_square(255.0), [[0, 1, 2, 3]], near: near)), "near: #{near}"
      refute taken?(self.class.game(wide_square(258.0), [[0, 1, 2, 3]], near: near)), "near: #{near}"
    end
  end

  # The marks of the four points of a face a whole across, +across+ to the viewer's side and
  # +ahead+ of it. A shape so small takes as fine points as the near limit asks for.
  def marks_of_face_far_off(across, ahead, near:)
    points = [[-0.5, 0.5], [0.5, 0.5], [0.5, -0.5], [-0.5, -0.5]].map { |x, y| [across + x, y, ahead] }
    rules, request = rules_and_request(self.class.game(points, [[0, 1, 2, 3]], near: near))
    rules.kept_points(request).map(&:mark)
  end

  def test_the_near_limit_sets_how_far_from_the_viewer_the_chip_reaches
    # At the near limit a line has when it gives none: 128 ahead and 64 to the side.
    assert_equal [nil] * 4, marks_of_face_far_off(62.0, 126.0, near: 0.25)
    assert_equal [:limited] * 4, marks_of_face_far_off(66.0, 126.0, near: 0.25)
    assert_equal [:limited] * 4, marks_of_face_far_off(62.0, 130.0, near: 0.25)
    # From twice as far a near limit, twice as far.
    assert_equal [nil] * 4, marks_of_face_far_off(126.0, 254.0, near: 0.5)
    assert_equal [nil] * 4, marks_of_face_far_off(126.0, 254.0, near: 4.0)
  end

  # A nearer limit than a line has when it gives none takes finer points, so it reaches less far.
  def test_a_nearer_limit_reaches_less_far
    assert_equal [nil] * 4, marks_of_face_far_off(14.0, 30.0, near: 0.05)
    assert_equal [:limited] * 4, marks_of_face_far_off(62.0, 126.0, near: 0.05)
  end

  # A large shape's far corners still land where they should.
  def test_a_shape_120_across_lands_its_corners
    points = [[-60.0, 60.0, 60.0], [60.0, 60.0, 60.0], [60.0, -60.0, 60.0], [-60.0, -60.0, 60.0]]
    game = self.class.game(points, [[0, 1, 2, 3]])
    corners = sent(game).flat_map(&:corners).map { |corner| corner.first(2) }.uniq.sort

    assert taken?(game)
    assert_equal [[0, -40], [0, 280], [320, -40], [320, 280]], corners
  end

  # ### Edges two faces share

  # A wall of two faces that lean on each other: the left one inside the box, the right one reaching
  # past it, so the chip draws the first from its own corners and the second is cut to the box. The
  # edge they share runs off the bottom of the screen to a corner that the viewer's moves carry
  # across the box's line.
  WALL = PlaceGames::WALL

  def test_no_gap_along_an_edge_shared_across_the_boxs_line
    rules, request = rules_and_request(self.class.game(WALL, [[0, 1, 2, 3], [1, 4, 5, 2]], picture: WHITE))
    spots = (0...60).map { |step| [(step % 7) * 0.0031, -0.012 + (step * 0.0004), 0.0] }

    assert_no_gap(rules, request.with(clip: [60, 140, 220, 240]), spots)
  end

  # A floor of two faces whose shared edge runs from far ahead to behind the viewer, so both are cut
  # at the near limit, each going round that edge the other way.
  FLOOR = Ractor.make_shareable([[-8.0, -1.0, 6.0], [0.3, -1.0, 6.0], [-0.2, -1.0, -2.0], [-8.0, -1.0, -2.0], [8.0, -1.0, 6.0],
                                 [8.0, -1.0, -2.0]])

  def test_no_gap_along_an_edge_shared_through_the_near_limit
    rules, request = rules_and_request(self.class.game(FLOOR, [[0, 1, 2, 3], [1, 4, 5, 2]], picture: WHITE))
    spots = (0...60).map { |step| [(step % 11) * 0.0137, 0.0, step * 0.0131] }

    assert_no_gap(rules, request.with(clip: [60, 155, 260, 240]), spots)
  end

  # The same floor with the near side of one face only behind the viewer: that face is cut, its
  # neighbour is the chip's, and the edge between them is whole on both.
  HALF_CUT_FLOOR = PlaceGames::HALF_CUT_FLOOR

  def test_no_gap_along_an_edge_between_a_cut_face_and_a_whole_one
    rules, request = rules_and_request(self.class.game(HALF_CUT_FLOOR, [[0, 1, 2, 3], [1, 4, 5, 2]], picture: WHITE))
    spots = (0...60).map { |step| [(step % 11) * 0.0137, 0.0, step * 0.0031] }

    assert_no_gap(rules, request.with(clip: [120, 150, 190, 200]), spots)
  end

  # A narrow floor cut at a near limit far enough ahead that the cut is on the screen. The two faces
  # go round the edge they share opposite ways, and both work its cut out from the end in front: one
  # corner, not two a pixel apart.
  CUT_FLOOR = Ractor.make_shareable([[-0.9, -1.0, 6.0], [0.1, -1.0, 6.0], [-0.3, -1.0, -2.3], [-0.9, -1.0, -2.3],
                                     [0.9, -1.0, 6.0], [0.9, -1.0, -2.3]])

  def test_two_faces_cut_the_edge_they_share_at_one_corner
    rules, request = rules_and_request(self.class.game(CUT_FLOOR, [[0, 1, 2, 3], [1, 4, 5, 2]], near: 2.0))
    apart = (0...200).reject do |step|
      triangles = rules.triangles(seen_from(request, [(step % 17) * 0.0029, 0.0, step * 0.0019]))
      corners = triangles.flat_map(&:corners).map { |corner| corner.first(2) }
      cut_row = corners.map(&:last).max
      corners.filter_map { |x, y| x if y == cut_row }.uniq.length == 3
    end

    assert_empty apart, "the two faces cut their edge apart from #{apart.length} of 200 places"
  end

  # A window's edge cuts across the shared edge: the drawing area holds both faces to it.
  def test_no_gap_along_a_shared_edge_in_a_window
    rules, request = rules_and_request(self.class.game(WALL, [[0, 1, 2, 3], [1, 4, 5, 2]], picture: WHITE))
    (0...20).each do |step|
      window = [100 + (step % 5), 50 + step, 190 - (step % 3), 110 + step]

      assert_no_gap(rules, request.with(clip: window), [[step * 0.0031, step * 0.0017, 0.0]])
    end
  end

  # ### The records the chip's loop reads

  # A record holds where its corners' points are kept, in the order 1, 0, 2, 3, eight bytes a point
  # past a first one kept for no point; the picture's window; the command; the corners' places on
  # the picture, with the colour table by the first and the page by the second; and, without
  # perspective, nothing more.
  def test_a_record_is_the_faces_corners_texels_and_picture
    rules, request = rules_and_request(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]]))
    picture = PS1::PlaceFaces::Picture.new(width: 8, height: 8, window: 0xE2000000, table: 0x1234_0000, page: 0x0056_0000)

    record = [0x0008_0010, 0x0020_0018, 0xE2000000, 0x2D00_0000, 0x1234_0008, 0x0056_0000,
              0x0800_0808, 0]

    assert_equal [record], records_of(rules, request, [picture])
  end

  # A face the loop cannot send as it is names the point kept for no point, so it is always handed
  # to the slower way: one whose picture the game changes to one of another size, and one whose
  # picture runs further than the chip's texels reach.
  def test_a_face_the_loop_cannot_send_names_no_point
    picture = PS1::PlaceFaces::Picture.new(width: 8, height: 8, window: 0, table: 0, page: 0)
    longer = { on_picture: [[0, 0], [264, 0], [264, 8], [0, 8]] }
    [{ slot_change: true, other_side: 16 }, longer].each do |settings|
      rules, request = rules_and_request(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]], **settings))
      record = records_of(rules, request, [picture, picture]).first

      assert_equal [0, 0], record.first(2), "#{settings.keys.first}"
    end
  end

  # Pictures of one size leave a face's places on its picture where they are, so the loop sends
  # it though the game changes which it shows.
  def test_a_face_whose_pictures_are_of_one_size_names_its_points
    picture = PS1::PlaceFaces::Picture.new(width: 8, height: 8, window: 0, table: 0, page: 0)
    rules, request = rules_and_request(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]], slot_change: true))
    record = records_of(rules, request, [picture, picture]).first

    refute_includes record.first(2), 0
  end

  # A face going the slow way is still drawn, its picture the one its slot shows.
  def test_a_face_whose_picture_the_game_changes_is_still_drawn
    refute_empty sent(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]], slot_change: true, other_side: 16))
  end

  # ### In perspective

  def test_the_loop_takes_a_line_in_perspective
    assert taken?(self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]], perspective: :every_16_pixels))
  end

  # Every face a lit line's loop sends in one piece is one the cells rule would send whole
  # (FacePieces.one_cell?), so it bends its picture no more than that rule allows.
  def test_a_lit_face_sent_in_one_piece_bends_no_more_than_the_cells_rule
    assert_every_face_sent_whole("bend too far", light: [1.0, 1.0, 1.0, 1.0]) do |rules, drawing|
      one_cell?(rules, drawing)
    end
  end

  # A face with no light is cut into equal pieces instead (PS1::NearPieces), and one the loop sends
  # in one piece is one that rule does not cut, nor any edge of it, which a face beside it may
  # share.
  def test_a_face_with_no_light_sent_in_one_piece_is_one_the_pieces_rule_does_not_cut
    assert_every_face_sent_whole("are cut by the pieces rule") do |rules, drawing|
      rules.piece_counts(drawing, 0) == [1, 1] && rules.side_counts(drawing, 0).all?(1)
    end
  end

  # A far face goes in one piece, and a face close to the viewer does not.
  def test_a_far_face_goes_in_one_piece_and_a_near_one_in_cells
    ahead = lambda do |distance|
      points = [[-0.5, 0.5], [0.5, 0.5], [0.5, -0.5], [-0.5, -0.5]].map { |x, y| [x, y, distance] }
      game = self.class.game(points, [[0, 1, 2, 3]], perspective: :every_16_pixels)
      rules, request = rules_and_request(game)
      rules.one_piece?(request, 0)
    end

    assert ahead.call(8.0)
    refute ahead.call(1.0)
  end

  # The largest face there is, the whole box, with its nearness changing as much as it is held
  # to from its top to its bottom: the sums its slopes are worked out by stay inside a word.
  def test_the_largest_faces_slopes_stay_inside_a_word
    left, top, right, bottom = PS1::PlaceFaces::BOX.map { |line| line * 16 }
    far = 1 << 20
    near = far * 17
    face = [[left, top, 0, 0, far], [right, top, 0, 0, far],
            [right, bottom, 0, 0, near], [left, bottom, 0, 0, near]]
    change = PS1::FacePieces::MOST_NEARNESS_CHANGE
    places_down = (bottom - top) >> PS1::FacePieces::PLACE_SHIFT
    down = (change << PS1::FacePieces::SLOPE_SHIFT) / places_down

    assert_equal [0, down], PS1::FacePieces.nearness_slopes(face)
  end

  # One face of the four points, its picture's corners as #game lays them.
  LISTED_FACE = Ractor.make_shareable(
    [0, 0, 0, 0, 0, 1, 8 << 16, 0, 0, 2, 8 << 16, 8 << 16, 0, 3, 0, 8 << 16, 0]
  )

  # The points of a face somewhere in front: a square of some size turned any way, at any depth
  # and as far to a side as the box reaches, and one in four with a corner out of its plane.
  private def any_face(random)
    depth = 0.5 * (80.0**random.rand)
    middle = [depth * random.rand(-3.0..3.0), depth * random.rand(-1.5..1.5), depth]
    across, down = two_arrows(random)
    half = 0.125 * (16.0**random.rand)
    corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map do |right, under|
      middle.zip(across, down).map { |at, a, d| at + (half * ((right * a) + (under * d))) }
    end
    corners[2] = corners[2].map { |at| at + random.rand(-half..half) } if random.rand(4).zero?
    corners.flatten.map { |number| (number * ONE).round }
  end

  # Two arrows one long, square to each other, pointing any way.
  private def two_arrows(random)
    any = -> { Array.new(3) { random.rand(-1.0..1.0) } }
    unit = ->(arrow) { arrow.map { |part| part / Math.sqrt(arrow.sum { |n| n * n }) } }
    first = unit.call(any.call)
    other = any.call
    along = first.zip(other).sum { |a, b| a * b }
    [first, unit.call(other.zip(first).map { |part, a| part - (along * a) })]
  end

  # Would the cells rule send the face of +drawing+, whole on the screen or not, as one piece?
  private def one_cell?(rules, drawing)
    view = drawing.view
    bits = PS1::PlaceFaces.point_bits(drawing.points, near: view.near, focal: view.focal)
    corners = rules.kept_points(drawing).first(4).map do |point|
      [point.x * 16, point.y * 16, 0, 0, PS1::PlaceFaces.nearness(point.depth, bits)]
    end
    PS1::FacePieces.one_cell?(corners, drawing.view.perspective)
  end

  # Draws faces of every size and lean, flat and not, anywhere in front that the box holds, and
  # asks the block of each one the loop sends in one piece: it must answer true.
  private def assert_every_face_sent_whole(wrongly, **settings)
    %i[every_16_pixels every_pixel].each do |perspective|
      game = self.class.game(SQUARE_POINTS, [[0, 1, 2, 3]], perspective: perspective, **settings)
      rules, request = rules_and_request(game)
      faces = settings.key?(:light) ? request.faces : LISTED_FACE
      random = Random.new(7)
      whole = cut = 0
      wrong = (0...6000).reject do
        drawing = request.with(points: any_face(random), faces: faces)
        next (cut += 1) || true unless rules.one_piece?(drawing, 0)

        whole += 1
        yield rules, drawing
      end

      assert_empty wrong, "#{perspective}: #{wrong.length} of #{whole} in one piece #{wrongly}"
      assert_operator whole, :>, 500, "#{perspective}: the faces tried are nearly all cut"
      assert_operator cut, :>, 500, "#{perspective}: nearly every face tried is one piece"
    end
  end

  private def records_of(rules, request, pictures)
    rules.records(request.line, faces: request.faces, points: request.points, pictures: pictures)
  end

  private def area(triangle)
    (ax, ay), (bx, by), (cx, cy) = triangle.corners.map { |corner| corner.first(2) }
    (((bx - ax) * (cy - ay)) - ((cx - ax) * (by - ay))).abs
  end

  # Draws the request from each of +spots+ on a screen of UNDER, and finds no pixel of UNDER left
  # inside its clip, which the faces cover.
  private def assert_no_gap(rules, request, spots)
    left, top, right, bottom = request.clip
    screen = Reference::Framebuffer.new(width: 320, height: 240, fill: UNDER)
    spots.each do |spot|
      (top...bottom).each { |y| (left...right).each { |x| screen.set_pixel(x, y, UNDER) } }
      rules.draw_place(screen, seen_from(request, spot))
      gaps = (top...bottom).flat_map { |y| (left...right).filter_map { |x| [x, y] if screen.pixel(x, y) == UNDER } }

      assert_empty gaps.first(5), "seen from #{spot}: #{gaps.length} pixels showed through"
    end
  end
end
