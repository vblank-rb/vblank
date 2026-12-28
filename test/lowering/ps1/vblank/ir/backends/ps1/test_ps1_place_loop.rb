# frozen_string_literal: true

require "test_helper"
require "pack_place_games"
require "place_games"
require "tmpdir"

# A place's faces drawn by the maths chip's loop (PS1::Runtime::PlaceLoop), played in Beetle PSX
# and checked against the interpreter, which draws them by the same rules written in Ruby
# (PS1::PlaceFaces): every pixel of every pass. Each game here is one a different way through the
# loop goes wrong in.
class TestPS1PlaceLoop < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  WALL = PlaceGames::WALL
  HALF_CUT_FLOOR = PlaceGames::HALF_CUT_FLOOR

  STRIPES = Ractor.make_shareable(Array.new(64) { |k| k.even? ? 0x7FFF : 0x001F })

  # A floor running from far ahead to behind the viewer, whose face is cut at the near limit; a
  # square the chip draws from its own corners; and a wall past the box the chip draws across,
  # which lies over that square. The slow faces go to the chip's port between the fast ones in the
  # list, so each must come out in its turn: the wall over the square before it.
  FLOOR_AND_WALLS = Ractor.make_shareable(
    [[-9.0, -1.0, 8.0], [9.0, -1.0, 8.0], [9.0, -1.0, -3.0], [-9.0, -1.0, -3.0], # the floor
     [-1.0, 1.0, 4.0], [1.0, 1.0, 4.0], [1.0, -1.0, 4.0], [-1.0, -1.0, 4.0],     # the square
     [-20.0, 3.0, 2.0], [0.2, 3.0, 2.0], [0.2, -0.3, 2.0], [-20.0, -0.3, 2.0]]   # the wall
  )
  FLOOR_FACE = [0, 1, 2, 3].freeze
  SQUARE_FACE = [4, 5, 6, 7].freeze
  WALL_FACE = [8, 9, 10, 11].freeze

  # A square one whole to each side, at +z+ wholes ahead.
  def self.square(z) = [[-1.0, 1.0, z], [1.0, 1.0, z], [1.0, -1.0, z], [-1.0, -1.0, z]]

  # A game drawing one place of +points+ and +faces+ (each its corners' point numbers) by the lines
  # +lines+ (each draw_place's own settings), the viewer moved by +step+ each pass.
  def self.game(points: square(3.0), faces: [[0, 1, 2, 3]], lines: [{}], step: [0.0, 0.0],
                changes_picture: false)
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    listed = faces.map { |numbers| { points: numbers, picture: :tile, on_picture: corners } }
    VBlank.game("PLACE LOOP", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :other, width: 8, height: 8, data: STRIPES.reverse if changes_picture
      place :shape, points: points, faces: listed, pictures: changes_picture ? %i[tile other] : []
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      game_loop do
        passes += 1
        eye.move :left, by: step[0]
        eye.move :ahead, by: step[1]
        eye.move :up, by: step.fetch(2, 0.0)
        change_picture :shape, slot: :tile, to: :other if changes_picture && passes == 3
        clear_screen :black
        lines.each { |line| draw_place :shape, seen_by: eye, perspective: :none, **line }
      end
    end
  end

  # Is every line of +game+ drawn by the loop, so that the check below is of the loop?
  private def assert_drawn_by_the_loop(game)
    rules = PS1::PlaceFaces.new(game.program(console: :ps1))

    refute_empty rules.lines
    assert(rules.lines.all? { |line| rules.takes?(line) })
  end

  # A game of +settings+ (.game), played +frames+ frames with every pass checked.
  private def assert_loop_draws_as_interpreter(frames: 6, **settings)
    game = self.class.game(**settings)
    assert_drawn_by_the_loop(game)
    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: frames)
    pass
  end

  def test_a_face_ahead_drawn_the_fast_way
    assert_loop_draws_as_interpreter
  end

  def test_shapes_put_at_spots_and_turned
    quarter = { right: [0, 1, 0], up: [-1, 0, 0], ahead: [0, 0, 1] }
    lines = [{ at: [-2.0, 0.0, 6.0] }, { at: [2.0, 0.5, 5.0], facing: quarter }]
    assert_loop_draws_as_interpreter(points: self.class.square(0.0), lines: lines, step: [0.1, 0.0])
  end

  # Lines that turn the points alike share them, and one that does not turns its own, as the
  # viewer moves and as it stands.
  def test_lines_that_turn_the_points_alike_and_not
    lines = [{}, { perspective: :every_16_pixels, window: [0, 100, 320, 240] }, { near: 1.0 },
             { both_sides: true, window: [0, 0, 160, 120] }, { view_angle: 60 }, {}]
    faces = [SQUARE_FACE, FLOOR_FACE, WALL_FACE]
    [[0.07, 0.04], [0.0, 0.0]].each do |step|
      assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, lines: lines,
                                       step: step)
    end
  end

  # A line whose near limit is farther than the one before it moves no count of drawings on, yet
  # must not take that line's points: the square here is in front of one limit and not the other.
  def test_a_line_with_a_farther_near_limit_turns_the_points_again
    points = self.class.square(1.5) + self.class.square(4.0)
    lines = [{ near: 1.0, faces: [1, 1] }, { near: 2.0, faces: [0, 0] }] # long enough for all eight points
    assert_loop_draws_as_interpreter(points: points, faces: [SQUARE_FACE.map { |n| n - 4 }, SQUARE_FACE],
                                     lines: lines, step: [0.05, 0.0])
  end

  def test_a_face_seen_from_behind_and_from_both_sides
    assert_loop_draws_as_interpreter(faces: [[3, 2, 1, 0], [0, 1, 2, 3]])
    assert_loop_draws_as_interpreter(faces: [[3, 2, 1, 0]], lines: [{ both_sides: true }])
  end

  def test_a_window_and_a_line_outside_it
    assert_loop_draws_as_interpreter(lines: [{ window: [100, 70, 180, 130] }], step: [0.05, 0.0])
    assert_loop_draws_as_interpreter(lines: [{ window: [0, 0, 40, 40] }])
  end

  # Two faces that share an edge, the edge swept by a walking viewer across the box's line, the
  # near limit and a window's edge. The rules in Ruby leave no gap there (test_ps1_place_faces),
  # so the cartridge, the same to the pixel, leaves none.
  def test_faces_sharing_an_edge
    faces = [[0, 1, 2, 3], [1, 4, 5, 2]]
    window = { window: [100, 50, 190, 110] }
    [[WALL, {}], [WALL, window], [HALF_CUT_FLOOR, {}]].each do |points, line|
      assert_loop_draws_as_interpreter(points: points, faces: faces, lines: [line],
                                       step: [0.004, 0.003], frames: 14)
    end
  end

  def test_slow_faces_and_fast_ones_in_turn
    faces = [SQUARE_FACE, FLOOR_FACE, SQUARE_FACE, WALL_FACE]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, step: [0.07, 0.04],
                                     frames: 16)
  end

  # Four faces around the viewer that run from behind it to two wholes ahead: a wall at each side,
  # a floor and a ceiling. Each is cut at the near limit, and starts just outside a small window,
  # past one side of it each. A viewer that slides brings them in a pixel at a time, so a face
  # passed over as out of view while any of it is in view shows.
  TUBE = Ractor.make_shareable(
    [[-1.0, 0.5, 2.0], [-1.0, 0.5, -1.0], [-1.0, -0.5, -1.0], [-1.0, -0.5, 2.0], # left
     [1.0, 0.5, -1.0], [1.0, 0.5, 2.0], [1.0, -0.5, 2.0], [1.0, -0.5, -1.0],     # right
     [-0.5, -0.7, 2.0], [0.5, -0.7, 2.0], [0.5, -0.7, -1.0], [-0.5, -0.7, -1.0], # floor
     [-0.5, 0.7, -1.0], [0.5, 0.7, -1.0], [0.5, 0.7, 2.0], [-0.5, 0.7, 2.0]]     # ceiling
  )

  def test_faces_cut_at_the_near_limit_as_they_come_into_view
    faces = Array.new(4) { |k| Array.new(4) { |corner| (k * 4) + corner } }
    line = { window: [100, 70, 220, 170], both_sides: true }
    [[0.02, 0.0, 0.01], [-0.02, 0.0, -0.01]].each do |step|
      assert_loop_draws_as_interpreter(points: TUBE, faces: faces, lines: [line], step: step,
                                       frames: 24)
    end
  end

  # Four faces that each run from ahead to behind the viewer with only their last corner in view:
  # one to the left, one to the right, one below and one above. Each is drawn alone, so that no
  # other covers what it would lose by being passed over.
  LAST_CORNER_IN_VIEW = Ractor.make_shareable(
    [[[-1.0, 0.5, 2.0], [-1.0, 0.5, -1.0], [-1.0, -0.5, -1.0], [0.0, -0.2, 2.0]], # left
     [[1.0, 0.5, 2.0], [1.0, 0.5, -1.0], [1.0, -0.5, -1.0], [0.0, -0.2, 2.0]],    # right
     [[-0.5, -0.9, 2.0], [0.5, -0.9, 2.0], [0.5, -0.9, -1.0], [0.0, 0.0, 2.0]],   # below
     [[-0.5, 0.9, 2.0], [0.5, 0.9, 2.0], [0.5, 0.9, -1.0], [0.0, 0.0, 2.0]]]      # above
  )

  def test_a_face_cut_at_the_near_limit_with_only_its_last_corner_in_view
    line = { window: [100, 70, 220, 170], both_sides: true }
    LAST_CORNER_IN_VIEW.each do |points|
      assert_loop_draws_as_interpreter(points: points, lines: [line], frames: 2)
    end
  end

  # A floor and a ceiling that run behind the viewer, whose far edges slide across the window's
  # bottom and top a third of a pixel a frame as the viewer rises, so that each is for some frames
  # only a row or two inside the window.
  def test_a_face_cut_at_the_near_limit_a_pixel_inside_the_window
    floor = [[-0.5, -0.5625, 2.0], [0.5, -0.5625, 2.0], [0.5, -0.5625, -1.0], [-0.5, -0.5625, -1.0]]
    ceiling = [[-0.5, 0.6625, -1.0], [0.5, 0.6625, -1.0], [0.5, 0.6625, 2.0], [-0.5, 0.6625, 2.0]]
    assert_loop_draws_as_interpreter(points: floor + ceiling,
                                     faces: [[0, 1, 2, 3], [4, 5, 6, 7]],
                                     lines: [{ window: [100, 70, 220, 170], both_sides: true }],
                                     step: [0.0, 0.0, 0.004], frames: 24)
  end

  # A square thousands of wholes ahead through the narrowest views, every corner in front and
  # marked only for its depth. It is in view, though its numbers are too big for the test that
  # passes over a face out of view, so a face whose first corner is this far ahead is not tested.
  def test_a_face_far_past_the_chips_depth_seen_through_a_narrow_view
    square = [[-7.0, 7.0, 3300.0], [7.0, 7.0, 3300.0], [7.0, -7.0, 3300.0], [-7.0, -7.0, 3300.0]]
    %i[none every_16_pixels].each do |perspective|
      assert_loop_draws_as_interpreter(points: square, frames: 3,
                                       lines: [{ view_angle: 10, perspective: perspective }])
    end
  end

  # A face a few thousandths of a whole across, at a near limit so close that the numbers the chip
  # turns are a few units deep, with two far points that leave the place fewer fraction bits. A
  # corner cut there is rounded by many pixels, so the face may not be passed over before it is
  # cut, though its own corners are all past the window.
  def test_a_tiny_face_at_a_near_limit_so_close_that_a_cut_rounds_by_pixels
    unit = 1.0 / 512
    face = [[-3, -2, 2], [0, -5, 6], [-2, -1, 1]].map { |point| point.map { |n| n * unit } }
    far_points = [[60.0, 0.0, 0.0], [-60.0, 0.0, 0.0]]
    assert_loop_draws_as_interpreter(points: face + far_points, faces: [[0, 1, 2, 2]], frames: 3,
                                     lines: [{ near: 0.002, both_sides: true }])
  end

  # A floor wider than the chip can put on a screen, running behind the viewer: its corners ahead
  # are past the chip's reach and those behind are marked so, and it is still on the screen.
  def test_a_floor_past_the_chips_reach_and_behind_the_viewer
    floor = [[-40.0, -1.0, 4.0], [40.0, -1.0, 4.0], [40.0, -1.0, -3.0], [-40.0, -1.0, -3.0]]
    assert_loop_draws_as_interpreter(points: floor, step: [0.07, 0.0])
  end

  # A place as wide as the loop takes, with points just past the near limit, nearer than the chip
  # can divide at, and others further ahead or to the side than the chip holds. Each is marked,
  # and its face goes the slower way.
  WIDE_AND_CLOSE = Ractor.make_shareable([
    [-100.0, -1.0, 4.0], [100.0, -1.0, 4.0], [100.0, -1.0, 0.28], [-100.0, -1.0, 0.28],
    [-0.3, 0.3, 0.28], [0.3, 0.3, 0.29], [0.3, -0.3, 0.4], [-0.3, -0.3, 0.45],
    [-60.0, 40.0, 120.0], [60.0, 40.0, 120.0], [60.0, -40.0, 90.0], [-60.0, -40.0, 90.0]
  ])

  def test_a_wide_place_with_points_nearer_than_the_chip_divides_at
    faces = [[0, 1, 2, 3], [4, 5, 6, 7], [8, 9, 10, 11]]
    lines = [{ perspective: :none }, { perspective: :every_16_pixels },
             { perspective: :none, near: 0.05 }]
    assert_loop_draws_as_interpreter(points: WIDE_AND_CLOSE, faces: faces, lines: lines,
                                     step: [0.03, 0.002], frames: 12)
  end

  def test_a_wide_place_past_the_depths_and_widths_the_chip_holds
    faces = [[0, 1, 2, 3], [8, 9, 10, 11]]
    lines = [{ perspective: :none, at: [0.0, 0.0, 230.0] },
             { perspective: :every_16_pixels, at: [150.0, 0.0, 60.0] },
             { perspective: :none, at: [0.0, 0.0, 300.0] }]
    assert_loop_draws_as_interpreter(points: WIDE_AND_CLOSE, faces: faces, lines: lines,
                                     step: [0.5, 0.0])
  end
  # More faces than the list of drawing commands holds, so it is sent in the middle of a place,
  # and a slow face after it waits for it.
  def test_more_faces_than_one_list_holds
    squares = Array.new((2 * list_holds_faces) + 7, SQUARE_FACE)
    faces = [FLOOR_FACE, *squares, WALL_FACE, SQUARE_FACE]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, step: [0.07, 0.04],
                                     frames: 8)
  end

  # A slow face, then just as many fast ones as fill the list, then a slow face: the list is sent
  # as the loop comes to that last one, which must wait for it.
  def test_a_slow_face_as_the_list_has_just_been_sent
    faces = [FLOOR_FACE, *Array.new(list_holds_faces, SQUARE_FACE), WALL_FACE]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, frames: 4)
  end

  # Two lists' worth between the two slow faces: the list is back where it was when the first
  # slow face waited for it, and the last one must wait again.
  def test_a_slow_face_as_the_list_has_been_sent_twice_over
    faces = [FLOOR_FACE, *Array.new(2 * list_holds_faces, SQUARE_FACE), WALL_FACE]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, frames: 4)
  end

  # A place read from a data pack can name a point or a picture it does not have, which is the
  # player's file and not the game's to check: it is held to the last one, and the game plays.
  def test_a_data_packs_numbers_past_the_places_are_held_to_the_last
    Dir.mktmpdir do |folder|
      program = self.class.pack_game_with_numbers_past_the_places(folder)
      PS1::CheckedRun.new.run(program, frames: 4)
      assert_equal [[:numbers]], PS1::PlaceFaces.new(program).slow_lines.map(&:reasons)
    end
  end

  # The made-up room of PackPlaceGames, unlit and with every face of its slot drawn, its first
  # face showing a picture it does not list and its second a point past the most it can have.
  def self.pack_game_with_numbers_past_the_places(folder)
    copy = PackPlaceGames.copy_bytes
    faces = PackPlaceGames::PARTS[:faces]
    row = VBlank::IR::PlaceDrawing::FACE_STRIDE * 4
    copy[faces, 4] = [5000].pack("l<")
    copy[faces + row + 4, 4] = [40].pack("l<")
    path = File.join(folder, "made_up_level.bin")
    File.binwrite(path, copy)
    from = VBlank::Original::Game.new(
      title: "Made Up Level", setting: "MADE_UP_LEVEL", env: { "MADE_UP_LEVEL" => path },
      platform: :pc, settings_file: File.join(folder, "made_up_level.yml"),
      releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } }
    )
    builder = VBlank::Builder.new
    builder.instance_eval do
      pack = PackPlaceGames.room_pack(self, from)
      screen :bitmap, tear_free: true
      image :rock, width: 8, height: 8, colors: pack[:palette], places: pack[:walls].pixels(0, 64)
      image :moss, width: 8, height: 8, colors: pack[:palette],
                   places: pack[:walls].pixels(64, 64)
      place :room, points: pack[:points], faces: pack[:faces], pictures: %i[rock moss]
      eye = viewer :eye, at: [0.0, 0.25, -0.5]
      game_loop do
        clear_screen :black
        draw_place :room, seen_by: eye, both_sides: true, perspective: :none
        eye.turn :left, by: 2
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # How many faces the loop puts in an empty list before it sends it.
  # ### A line with `faces:`

  # Two squares that cross at the same depth, each with a picture of its own, so which was drawn
  # last shows; a wall past the box, which goes the slower way; and the floor, cut at the near
  # limit.
  CROSSED = Ractor.make_shareable(
    [*FLOOR_AND_WALLS, [-0.5, 1.5, 4.0], [1.5, 1.5, 4.0], [1.5, -0.5, 4.0], [-0.5, -0.5, 4.0]]
  )
  CROSSED_FACES = [SQUARE_FACE, [12, 13, 14, 15], FLOOR_FACE, WALL_FACE].freeze

  # A game drawing CROSSED's faces by a list of +numbers+, its slots of +width+, turned round by
  # one each pass where +turning+, so that its first number moves through its slots.
  def self.listed_game(numbers, turning: false, width: :word, **line)
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    declared = CROSSED_FACES.each_with_index.map do |points, k|
      { points: points, picture: k.odd? ? :other : :tile, on_picture: corners }
    end
    VBlank.game("PLACE LIST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :other, width: 8, height: 8, data: STRIPES.reverse
      place :shape, points: CROSSED, faces: declared, pictures: %i[tile other]
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      shown = list :shown, capacity: numbers.length + 1, width: width
      numbers.each { |number| shown.push(number) }
      passes = 0
      game_loop do
        passes += 1
        if turning
          shown.push(shown[0])
          shown.shift
        end
        eye.move :left, by: 0.05
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :none, faces: shown, **line
      end
    end
  end

  private def assert_list_draws_as_interpreter(numbers, frames: 6, **settings)
    game = self.class.listed_game(numbers, **settings)
    assert_drawn_by_the_loop(game)
    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: frames)
    pass
  end

  # Numbers past the last face and below nought are passed over, and one there twice is drawn
  # twice. The list's first number moves round its slots, whatever their width.
  def test_a_list_of_faces_drawn_in_its_order
    numbers = [1, 0, 4, -1, 2, 3, 100, 0]
    %i[byte half word].each do |width|
      assert_list_draws_as_interpreter(numbers, turning: true, width: width, frames: 10)
    end
  end

  # A byte keeps a number's low bits, its top bit the sign: 200 reads as -56, past no face.
  def test_a_list_of_numbers_as_its_slots_keep_them
    assert_list_draws_as_interpreter([200, 1, 256, 0], width: :byte)
  end

  def test_an_empty_list_and_one_of_no_face_of_the_place
    assert_list_draws_as_interpreter([])
    assert_list_draws_as_interpreter([9, -3])
  end

  # A list of more faces than the list of drawing commands holds, the slower ones among them, in
  # perspective and not, and from both sides.
  def test_a_long_list_with_slow_faces_between
    numbers = [2, *Array.new(list_holds_faces, 0), 3, 1, *Array.new(list_holds_faces, 1), 3]
    [{}, { perspective: :every_16_pixels }, { both_sides: true }].each do |line|
      assert_list_draws_as_interpreter(numbers, turning: true, frames: 6, **line)
    end
  end

  # The two variables the walk of a list writes, which the loop does not, are all the check leaves
  # out of the comparison: the game's own, and a place's others, are still held.
  def test_only_a_lists_walk_is_left_out_of_the_comparison
    program = self.class.listed_game([0]).program(console: :ps1)
    walk = %i[face listed].map { |part| VBlank::IR::PlaceDrawing.name_of(:shape, part) }

    assert_equal walk.sort, PS1::CheckedRun.uncompared_variables(program).to_a.sort
  end

  # Points of no face, which make a place's points many beside a list's few faces, so that the
  # list turns its own faces' points one at a time.
  UNMET = Ractor.make_shareable(Array.new(40) { |k| [(k % 5) - 2.0, (k / 5) - 4.0, 4.0] })

  # A list's points turned one at a time are marked behind the near limit and past the chip's
  # reach as all the points are, and no other line takes them for all of the place's, in either
  # order of the two.
  def test_a_short_list_of_a_place_with_many_points
    few = { faces: [2, 1, 0] }
    other = { faces: [1, 3] }
    points = FLOOR_AND_WALLS + [[-0.5, 0.5, 2.0], [0.5, 0.5, 2.0], [0.5, -0.5, 2.0],
                                [-0.5, -0.5, 2.0]] + UNMET
    faces = [FLOOR_FACE, SQUARE_FACE, WALL_FACE, [12, 13, 14, 15]]
    [[few], [few, {}], [{}, few], [few, other]].each do |lines|
      assert_loop_draws_as_interpreter(points: points, faces: faces, lines: lines,
                                       step: [0.07, 0.04])
    end
  end

  private def list_holds_faces
    list = PS1::Runtime::DrawList
    (list.limit_bytes(list::LIST_BYTES) / PS1::Runtime::PlaceLoop::NODE_BYTES) + 1
  end

  # Two lines of one place with near limits of their own, seen by a viewer that stands still: the
  # points turned for the first are marked by its limit, and are not the second's.
  def test_two_lines_of_a_place_with_near_limits_of_their_own
    wedge = [[-2.0, 1.0, 6.0], [2.0, 1.0, 1.0], [2.0, -1.0, 1.0], [-2.0, -1.0, 6.0]]
    assert_loop_draws_as_interpreter(points: wedge, lines: [{ near: 0.25 }, { near: 2.0 }])
  end

  # A triangle with four corners, one in the middle of a side: the half the loop tests first is
  # that side alone, with no area, and the face is seen all the same.
  def test_a_face_whose_first_half_has_no_area
    points = [[-1.0, 1.0, 2.0], [0.0, 0.0, 2.0], [1.0, -1.0, 2.0], [-1.0, -1.0, 2.0]]
    assert_loop_draws_as_interpreter(points: points)
  end

  # The same face turned the other way is not seen, though the half the loop could test alone is
  # a side with no area: beside one drawn, the screen holds only the one.
  def test_a_face_with_no_area_in_one_half_seen_from_behind
    points = [[-1.0, 1.0, 2.0], [0.15, 0.06, 2.25], [1.3, -0.88, 2.5], [-1.0, -1.0, 2.0]]
    faces = [[0, 1, 2, 3], [2, 1, 0, 3]]
    assert_loop_draws_as_interpreter(points: points, faces: faces, step: [0.005, 0.0035],
                                     frames: 16)
    assert_loop_draws_as_interpreter(points: points, faces: [faces.last], step: [0.005, 0.0035],
                                     frames: 16)
  end

  def test_a_face_that_is_not_flat
    warped = [[-1.0, 1.0, 3.0], [1.0, 1.0, 5.0], [1.0, -1.0, 3.0], [-1.0, -1.0, 5.0]]
    assert_loop_draws_as_interpreter(points: warped, step: [0.15, 0.0], frames: 10)
  end

  def test_a_face_whose_picture_the_game_changes
    assert_loop_draws_as_interpreter(changes_picture: true)
  end

  # A game showing other pictures of its place as it runs: two slots changed on passes of their
  # own, one by a number the game works out and one back to its first, seen by a straight line,
  # a line in perspective and a list. +side+ is the last picture's sides, the others' being 8,
  # and +lit+ lights the place, its records then longer.
  def self.changing_game(side, lit: false)
    points, faces = tiles(3, 4, 1.5)
    shown = faces.each_with_index.map do |numbers, at|
      picture = at.even? ? :tile : :other
      face = { points: numbers, picture: picture, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] }
      lit ? face.merge(light: [1.0, 0.2, 0.5, (at % 4) / 4.0]) : face
    end
    shaded = lit ? { shading: :dim } : {}
    last = Array.new(side * side) { |k| (k % 3).zero? ? 0x001F : 0x03E0 }
    VBlank.game("PLACE SLOTS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :other, width: 8, height: 8, data: STRIPES.reverse
      image :last, width: side, height: side, data: last
      shading :dim, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]] if lit
      place :shape, points: points, faces: shown, pictures: %i[tile other last], **shaded
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      chosen = 0
      listed = [0, 3, 4, 7, 11]
      game_loop do
        passes += 1
        chosen = passes / 2
        chosen = 0 if chosen > 2
        eye.move :left, by: 0.03
        change_picture :shape, slot: :tile, to: chosen
        change_picture :shape, slot: :other, to: :last if passes == 3
        change_picture :shape, slot: :other, to: :other if passes == 6
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :none, window: [0, 0, 160, 240]
        draw_place :shape, seen_by: eye, perspective: :every_16_pixels, window: [160, 0, 320, 240]
        draw_place :shape, seen_by: eye, perspective: :none, faces: listed, window: [0, 180, 320, 240]
      end
    end
  end

  # With pictures of one size the records are written again as they change; with a picture of
  # another size a face whose slot changes is drawn the slower way.
  def test_pictures_changed_on_several_slots
    [[8, false], [8, true], [16, false]].each do |side, lit|
      game = self.class.changing_game(side, lit: lit)
      assert_drawn_by_the_loop(game)
      PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 9)
      pass
    end
  end

  # Two faces five wholes ahead, one with a corner a row above the box the chip draws across and
  # one with a corner a row below it. Each is cut to the box, which rounds where its edges cross,
  # so a box test a row out, which would send either as it is, shows along an edge on the screen.
  ROWS_PAST_THE_BOX = Ractor.make_shareable(
    [[-6.0625, 8.03125, 5.0], [3.0, 2.0, 5.0], [3.0, -2.0, 5.0], [-3.0, 0.0, 5.0],
     [-3.0, 2.0, 5.0], [3.0, 0.0, 5.0], [3.0, -2.0, 5.0], [-9.0, -8.0, 5.0]]
  )

  def test_a_corner_a_row_past_the_box
    faces = [[0, 1, 2, 3], [4, 5, 6, 7]]
    line = { both_sides: true }
    rows = kept_points(self.class.game(points: ROWS_PAST_THE_BOX, faces: faces, lines: [line]))
    _, top, _, bottom = PS1::PlaceFaces::BOX

    assert_equal [top - 1, bottom + 1], [rows[0].y, rows[7].y], "the corners are not on the rows"
    faces.each do |face|
      assert_loop_draws_as_interpreter(points: ROWS_PAST_THE_BOX, faces: [face], lines: [line])
    end
  end

  # The points of +game+'s place as its one drawing keeps them on the first pass.
  private def kept_points(game)
    program = game.program(console: :ps1)
    requests = []
    recorder = Object.new
    recorder.define_singleton_method(:takes?) { |_| true }
    recorder.define_singleton_method(:draw_place) { |_, request| requests << request }
    VBlank::IR::Backends::Reference.new.draw_places_with(recorder).run(program, frames: 1)
    PS1::PlaceFaces.new(program).kept_points(requests.first)
  end

  # ### In perspective, where a face far enough goes the fast way and a nearer one is cut into cells

  # A floor of small faces, from behind the viewer to far off: +across+ faces by +deep+, each
  # +side+ wholes square, a whole below the eye.
  def self.tiles(across, deep, side)
    points = (0..deep).flat_map do |row|
      z = ((deep - row) * side) - 1.0
      (0..across).map { |column| [(column - (across / 2.0)) * side, -1.0, z] }
    end
    faces = (0...deep).flat_map do |row|
      (0...across).map do |column|
        at = (row * (across + 1)) + column
        [at, at + 1, at + across + 2, at + across + 1]
      end
    end
    [points, faces]
  end

  # Lines drawn in perspective, each with the others of its settings.
  def self.deep(*lines) = lines.map { |line| { perspective: :every_16_pixels, **line } }

  def test_a_floor_in_perspective
    points, faces = self.class.tiles(8, 12, 1.5)
    %i[every_16_pixels every_8_pixels every_pixel].each do |perspective|
      assert_loop_draws_as_interpreter(points: points, faces: faces, step: [0.11, 0.07], frames: 8,
                                       lines: [{ perspective: perspective }])
    end
  end

  def test_near_walls_and_floor_in_perspective
    faces = [SQUARE_FACE, FLOOR_FACE, SQUARE_FACE, WALL_FACE]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, step: [0.07, 0.04],
                                     lines: self.class.deep({}), frames: 16)
  end

  def test_a_window_and_both_sides_in_perspective
    points, faces = self.class.tiles(6, 8, 2.0)
    lines = self.class.deep({ window: [60, 120, 260, 220] },
                            { both_sides: true, at: [0.0, 3.0, 4.0] })
    assert_loop_draws_as_interpreter(points: points, faces: faces, lines: lines,
                                     step: [0.09, 0.05], frames: 8)
  end

  # A floor far wider than a small window: many of its faces are far enough to be one piece
  # only with every corner in the window, and some of them are partly or wholly outside it.
  def test_faces_about_as_far_as_one_piece_in_and_out_of_a_window
    points, faces = self.class.tiles(20, 8, 2.0)
    assert_loop_draws_as_interpreter(points: points, faces: faces, step: [0.09, 0.05], frames: 8,
                                     lines: self.class.deep({ window: [100, 80, 220, 200] }))
  end

  # Lines of one place with and without perspective, and one drawn from both sides: every loop.
  def test_lines_in_perspective_and_straight
    faces = [SQUARE_FACE, FLOOR_FACE, WALL_FACE]
    lines = [{ perspective: :none },
             { perspective: :every_16_pixels, window: [0, 120, 320, 240] },
             { perspective: :every_8_pixels, both_sides: true, window: [0, 0, 160, 120] }]
    assert_loop_draws_as_interpreter(points: FLOOR_AND_WALLS, faces: faces, lines: lines,
                                     step: [0.07, 0.04], frames: 8)
  end

  def test_a_floor_past_the_chips_reach_in_perspective
    floor = [[-40.0, -1.0, 4.0], [40.0, -1.0, 4.0], [40.0, -1.0, -3.0], [-40.0, -1.0, -3.0]]
    assert_loop_draws_as_interpreter(points: floor, lines: self.class.deep({}), step: [0.07, 0.0])
  end

  # Walls seen square on, or nearly, two wholes ahead: the left and right edges, half the height,
  # and how much farther the right edge is. They are from about 500 pixels wide to past the widest
  # box the chip draws across, 1,023, and up to past its tallest, 511. A wall this nearly square on
  # is one cell, sent whole however wide it is.
  WIDE_WALLS = Ractor.make_shareable(
    [[-3.0, 3.45, 0.5, 0.0], [-3.0, 3.45, 0.5, 0.05], [-3.2, 3.2, 3.2, 0.0],
     [-6.0, 6.0, 1.0, 0.0], [-6.5, 6.5, 3.5, 0.0]]
  )

  def test_a_wide_wall_seen_square_on_in_perspective
    WIDE_WALLS.each do |left, right, high, lean|
      wall = [[left, high, 2.0], [right, high, 2.0 + lean], [right, -high, 2.0 + lean],
              [left, -high, 2.0]]
      %i[every_16_pixels every_pixel].each do |perspective|
        assert_loop_draws_as_interpreter(points: wall, frames: 3, step: [0.013, 0.0],
                                         lines: [{ perspective: perspective }])
      end
    end
  end

  def test_a_face_that_is_not_flat_in_perspective
    warped = [[-1.0, 1.0, 3.0], [1.0, 1.0, 5.0], [1.0, -1.0, 3.0], [-1.0, -1.0, 5.0]]
    assert_loop_draws_as_interpreter(points: warped, step: [0.15, 0.0], frames: 10,
                                     lines: [{ perspective: :every_8_pixels }])
  end

  # A floor just under the eye that runs past it, so that of the pieces it is cut into some are
  # the processor's to cut, and beyond it a wall seen at a slant whose picture runs further than
  # the chip's texels reach, which the processor cuts in perspective. Either way round, the face
  # drawn second reads what drawing the first one left.
  def self.pieces_and_filler_game(floor_first:)
    floor = [[2.0, -0.1, -2.0], [-2.0, -0.1, -2.0], [-2.0, -0.1, 6.0], [2.0, -0.1, 6.0]]
    wall = [[-2.0, 1.5, 2.0], [1.5, 1.5, 9.0], [1.5, -0.05, 9.0], [-2.0, -0.05, 2.0]]
    faces = [{ points: [0, 1, 2, 3], picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] },
             { points: [4, 5, 6, 7], picture: :tile, on_picture: [[0, 0], [400, 0], [400, 8], [0, 8]] }]
    faces.reverse! unless floor_first
    VBlank.game("PIECES AND FILLER", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      place :shape, points: floor + wall, faces: faces
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        eye.move :ahead, by: 0.03
        eye.move :left, by: 0.02
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :every_8_pixels, window: [30, 30, 260, 190]
      end
    end
  end

  def test_near_pieces_cut_by_the_processor_and_a_face_it_fills_after_them
    [true, false].each do |floor_first|
      game = self.class.pieces_and_filler_game(floor_first: floor_first)
      assert_drawn_by_the_loop(game)
      PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 6)
    end
    pass
  end

  # A brick wall seen close, and a floor of one plain colour under it that shares its bottom
  # edge: the wall is cut finer than the floor's one texel, and the floor only as far as that
  # edge asks. The viewer walks up to them, both sides of each drawn, so that pieces come to
  # cross the near limit and leave the screen.
  def self.plain_floor_game
    points = [[1.0, 1.0, 1.0], [1.0, 1.0, 9.0], [1.0, -1.0, 9.0], [1.0, -1.0, 1.0],
              [-1.0, -1.0, 9.0], [-1.0, -1.0, 1.0]]
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    faces = [{ points: [0, 1, 2, 3], picture: :tile, on_picture: corners },
             { points: [3, 2, 4, 5], picture: :plain, on_picture: [[0, 0], [1, 0], [1, 1], [0, 1]] }]
    VBlank.game("PLAIN FLOOR", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :plain, width: 1, height: 1, data: [0x7C00]
      place :shape, points: points, faces: faces
      eye = viewer :eye, at: [0.0, 0.0, -2.0]
      game_loop do
        eye.move :ahead, by: 0.4
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :every_8_pixels, both_sides: true
      end
    end
  end

  def test_a_face_of_one_plain_colour_beside_a_near_wall
    game = self.class.plain_floor_game
    assert_drawn_by_the_loop(game)
    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 10)
    pass
  end

  # A line in perspective, whose near faces are cut into pieces.
  IN_PERSPECTIVE = Ractor.make_shareable([{ perspective: :every_16_pixels }])

  # A wall three wholes to the right, from two ahead to two behind: corners of it marked, and all
  # of it past the right side of the screen.
  WALL_PAST_THE_RIGHT = Ractor.make_shareable([[3.0, 1.0, 2.0], [3.0, 1.0, -2.0], [3.0, -1.0, -2.0], [3.0, -1.0, 2.0]])

  # A face of one line wholly past a side of the window is passed over, and the faces already in
  # the list stay in it.
  def test_a_face_wholly_past_a_side_keeps_the_faces_before_it
    assert_loop_draws_as_interpreter(points: self.class.square(30.0) + WALL_PAST_THE_RIGHT,
                                     faces: [[0, 1, 2, 3], [4, 5, 6, 7]], lines: IN_PERSPECTIVE)
  end

  # A face with a corner the chip marks, here for being farther than it can hold, is cut into
  # pieces that are each looked at for the mark, though it lies well inside the window.
  def test_a_face_too_far_for_the_chip_inside_the_window
    square = [[-1.5, 1.5, 150.0], [1.5, 1.5, 150.0], [1.5, -1.5, 150.0], [-1.5, -1.5, 150.0]]
    aside = [[59.0, 3.0, 120.0], [65.0, 3.0, 120.0], [65.0, -3.0, 120.0], [59.0, -3.0, 120.0]]
    [square, aside].each { |points| assert_loop_draws_as_interpreter(points: points, lines: IN_PERSPECTIVE) }
  end

  # A wall with a corner behind the viewer, seen from its back: each of its pieces is told front
  # or back on its own, and none is drawn.
  def test_no_piece_of_a_near_wall_seen_from_behind_is_drawn
    wall = [[1.0, 1.0, -1.0], [1.0, 1.0, 6.0], [1.0, -1.0, 6.0], [1.0, -1.0, -1.0]]
    assert_loop_draws_as_interpreter(points: self.class.square(30.0) + wall,
                                     faces: [[0, 1, 2, 3], [4, 5, 6, 7]], lines: IN_PERSPECTIVE)
  end

  # A floor that runs past the viewer, so that the processor cuts some of its pieces, then a face
  # the loop passes over, then one it draws: the loop goes on from face to face as before.
  def test_faces_after_one_with_pieces_the_processor_cuts
    floor = [[2.0, -0.1, -2.0], [-2.0, -0.1, -2.0], [-2.0, -0.1, 6.0], [2.0, -0.1, 6.0]]
    assert_loop_draws_as_interpreter(points: floor + WALL_PAST_THE_RIGHT + self.class.square(30.0),
                                     faces: [[0, 1, 2, 3], [4, 5, 6, 7], [8, 9, 10, 11]], lines: IN_PERSPECTIVE)
  end

  # A floor of 100 points, three of its faces drawn by a list, short enough that their points are
  # turned one at a time. Faces 40 and 49 show their picture +across+ times over, and where +side+
  # is not 8 the game changes the floor's picture to one of that size.
  def self.listed_floor_game(across: 1, side: 8)
    points, faces = tiles(9, 9, 1.5)
    once = [[0, 0], [8, 0], [8, 8], [0, 8]]
    over = [[0, 0], [8 * across, 0], [8 * across, 8], [0, 8]]
    shown = faces.each_with_index.map do |numbers, at|
      { points: numbers, picture: :tile, on_picture: [40, 49].include?(at) ? over : once }
    end
    last = Array.new(side * side) { |k| (k % 3).zero? ? 0x001F : 0x03E0 }
    VBlank.game("PLACE FLOOR LIST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :last, width: side, height: side, data: last
      place :shape, points: points, faces: shown, pictures: %i[tile last]
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      game_loop do
        passes += 1
        eye.move :left, by: 0.05
        change_picture :shape, slot: :tile, to: :last if side != 8 && passes == 3
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :none, faces: [40, 49, 50]
      end
    end
  end

  # A face that always goes the slower way names no points in its record, so a short list's points
  # are turned from the faces table for it: one whose picture runs past the chip's texels, and one
  # whose slot changes where the pictures differ in size.
  def test_a_short_list_of_faces_that_go_the_slower_way
    [{ across: 300 }, { side: 16 }].each do |settings|
      game = self.class.listed_floor_game(**settings)
      assert_drawn_by_the_loop(game)
      PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 6)
      pass
    end
  end

  # Sixty-four colours, so the picture is kept deeper than one of two colours, on a page of its
  # own.
  MANY_COLORS = Ractor.make_shareable(Array.new(64) { |k| (k * 0x1F3) & 0x7FFF })

  # A floor whose faces are far enough to go the fast way, straight in the left half of the screen
  # and in perspective in the right, so that each half reads a table of records of its own. On the
  # third pass the game changes the picture of the last slot, which every other face shows, to one
  # on another page.
  def self.halved_game
    points, faces = tiles(9, 9, 1.5)
    shown = faces.each_with_index.map do |numbers, at|
      { points: numbers, picture: at.even? ? :tile : :other,
        on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] }
    end
    VBlank.game("PLACE HALVES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      image :many, width: 8, height: 8, data: MANY_COLORS
      image :other, width: 8, height: 8, data: STRIPES.reverse
      place :shape, points: points, faces: shown, pictures: %i[tile many other]
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      game_loop do
        passes += 1
        change_picture :shape, slot: :other, to: :many if passes == 3
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: :none, window: [0, 0, 160, 240]
        draw_place :shape, seen_by: eye, perspective: :every_16_pixels, window: [160, 0, 320, 240]
      end
    end
  end

  def test_a_changed_picture_written_into_each_table_of_records
    game = self.class.halved_game
    assert_drawn_by_the_loop(game)
    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 6)
    pass
  end

  # The loop's picture is compared like any other: a fill with its rule a pixel out fails the run.
  class ShiftedFill < PS1::PolygonFill
    def paint(screen, corners, area, picture, pixels, bordered: false)
      super(screen, corners.map { |x, y, u, v| [x + 1, y, u, v] }, area, picture, pixels, bordered: bordered)
    end
  end

  def test_a_fill_a_pixel_out_is_caught
    game = self.class.game
    assert_drawn_by_the_loop(game)
    checked = PS1::CheckedRun.new.use_polygon_fill(ShiftedFill.new)
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked.run(game.program(console: :ps1), frames: 4)
    end

    assert_match(/picture differs/, error.message)
  end
end
