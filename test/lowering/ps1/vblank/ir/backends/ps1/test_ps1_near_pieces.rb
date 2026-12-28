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

  # A game drawing one place of +points+ and +faces+ (each the numbers of its corners' points),
  # in perspective.
  def self.game(points, faces)
    listed = faces.map { |corners| { points: corners, picture: :tile, on_picture: CORNERS_OF_PICTURE } }
    VBlank.game("NEAR PIECES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: WHITE
      place :shape, points: points, faces: listed
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :every_8_pixels
      end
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
    rules, request = rules_and_request(LitCorridor::GAME)
    cracked = [0.0, 1.3, 4.0].product([0, 17, 45, 90]).reject do |ahead, degrees|
      screen = Reference::Framebuffer.new(width: 320, height: 240, fill: 0x001F)
      paint(screen, rules, request, rules.triangles_in_pieces(seen_from(request, ahead, degrees)))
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

  # The corridor's mortar lines, and every other straight line of its pictures, are drawn within two
  # pixels of where they belong by every piece the chip turns, down the middle of it, at a slant
  # and most of a whole from a wall. A piece crossing the near limit is left out, and so is a view
  # half a whole from a wall: there a piece is one texel of the picture, and its corners can name
  # only whole texels, many pixels apart.
  def test_a_straight_line_of_a_picture_stays_within_two_pixels
    require File.expand_path("examples/lit_corridor.rb", VBlank.root)
    rules, request = rules_and_request(LitCorridor::GAME)
    worst = [[1.0, 20, 0.0], [0.9, 35, 0.3], [0.0, 0, 0.0], [4.0, 45, -0.5]].map do |ahead, degrees, across|
      worst_line_distance(rules, seen_from(request, ahead, degrees, across))
    end

    assert_operator worst.max, :<=, 2.0, "pixels, view by view: #{worst.map { |each| each.round(1) }}"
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

  def rules_and_request(game)
    program = game.program(console: :ps1)
    recorder = Recorder.new
    Reference.new.draw_places_with(recorder).run(program, frames: 1)
    [PS1::PlaceFaces.new(program), recorder.requests.last]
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
