# frozen_string_literal: true

require "test_helper"

# A lit place drawn by the maths chip's loop (PS1::Runtime::PlaceLoop), played in Beetle PSX and
# checked against the interpreter, which draws it by the same rules written in Ruby
# (PS1::PlaceFaces): every pixel of every pass. A face's colour at each corner is in its record,
# and the light a game adds to a point is written into the records as the game changes it.
class TestPS1PlaceLight < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # A picture of white and two colours, which light darkens by different amounts of each.
  PICTURE = Ractor.make_shareable(Array.new(64) { |k| [0x7FFF, 0x2A9F, 0x6308][k % 3] })

  # A shading's colours, and its eight levels, darkest first: the chip reads only how many.
  SHADES = Ractor.make_shareable([0x7FFF, 0x0000])
  LEVELS = Ractor.make_shareable(Array.new(8) { |level| level < 4 ? [1, 1] : [0, 1] })

  WHOLE = Ractor.make_shareable([[0, 0], [8, 0], [8, 8], [0, 8]])

  # A floor of small faces, from behind the viewer to far off, a whole below the eye: +across+ faces
  # by +deep+, each +side+ wholes square. Every corner has a light of its own, some past one and
  # some below nought once the game adds to it.
  def self.floor(across, deep, side)
    points = (0..deep).flat_map do |row|
      z = ((deep - row) * side) - 1.0
      (0..across).map { |column| [(column - (across / 2.0)) * side, -1.0, z] }
    end
    faces = (0...deep).flat_map do |row|
      (0...across).map do |column|
        at = (row * (across + 1)) + column
        light = Array.new(4) { |k| (((row * 5) + (column * 3) + (k * 7)) % 11) / 10.0 }
        { points: [at, at + 1, at + across + 2, at + across + 1], picture: :tile,
          on_picture: WHOLE, light: light }
      end
    end
    [points, faces]
  end

  # A square that runs past the box the chip draws across, over the floor's far end.
  WIDE_WALL = Ractor.make_shareable([[-20.0, 3.0, 4.0], [0.2, 3.0, 4.0], [0.2, -0.3, 4.0],
                                     [-20.0, -0.3, 4.0]])

  # The floor and the wall.
  def self.room(across = 4, deep = 6)
    points, faces = floor(across, deep, 1.5)
    at = points.length
    wall = { points: [at, at + 1, at + 2, at + 3], picture: :tile, on_picture: WHOLE,
             light: [1.0, 0.2, 0.4, 0.8] }
    [points + WIDE_WALL, faces + [wall]]
  end

  # A game drawing the room by the lines +lines+ (each draw_place's own settings), the viewer moved
  # by +step+ each pass. +lamp+, a list of [pass, point, value], adds +value+ to a point's light on
  # that pass; a value of nil takes the list's last item instead.
  def self.game(lines: [{}], step: [0.07, 0.04], lamp: [], listed: nil, size: [], shape: nil)
    points, faces = shape || room(*size)
    VBlank.game("PLACE LIGHT", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PICTURE
      shading :fade, colors: SHADES, levels: LEVELS
      shape = place :room, shading: :fade, points: points, faces: faces
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      shown = listed && [*listed]
      game_loop do
        passes += 1
        eye.move :left, by: step[0]
        eye.move :ahead, by: step[1]
        lamp.each do |pass, point, value|
          next unless value

          shape.point_lights[point] = value if passes == pass
        end
        shape.point_lights.pop if lamp.any? { |_, _, value| value.nil? } && passes == 99
        clear_screen :black
        lines.each do |line|
          draw_place :room, seen_by: eye, perspective: :none, faces: shown, **line
        end
      end
    end
  end

  private def assert_lit_loop_draws_as_interpreter(frames: 6, **settings)
    game = self.class.game(**settings)
    program = game.program(console: :ps1)
    rules = PS1::PlaceFaces.new(program)

    assert(rules.lines.all? { |line| rules.takes?(line) }, "a lit line is drawn the slower way")
    PS1::CheckedRun.new.run(program, frames: frames)
    pass
  end

  # A lit floor, its near faces cut at the near limit, under a wall past the box: every corner's
  # colour is the interpreter's.
  def test_a_lit_floor_and_wall
    assert_lit_loop_draws_as_interpreter(frames: 8)
  end

  def test_a_lit_floor_from_both_sides_in_a_window
    lines = [{ both_sides: true, window: [60, 100, 260, 220] }]
    assert_lit_loop_draws_as_interpreter(lines: lines)
  end

  def test_a_lit_floor_in_perspective
    %i[every_16_pixels every_pixel].each do |perspective|
      assert_lit_loop_draws_as_interpreter(lines: [{ perspective: perspective }], frames: 8)
    end
  end

  # A lit place drawn lit and unlit, straight and in perspective: each line reads records of its
  # own.
  def test_lit_and_unlit_lines_of_one_place
    lines = [{ window: [0, 0, 160, 240] }, { window: [160, 0, 320, 240], lit: false },
             { perspective: :every_16_pixels, window: [0, 180, 320, 240] }]
    assert_lit_loop_draws_as_interpreter(lines: lines)
  end

  # A near wall whose light falls off slowly, so that many of its pieces have corners within one
  # step and are drawn flat.
  SLOWLY_LIT_WALL = Ractor.make_shareable(
    [[[1.0, 1.0, 1.0], [1.0, 1.0, 9.0], [1.0, -1.0, 9.0], [1.0, -1.0, 1.0]],
     [{ points: [1, 0, 3, 2], picture: :tile, on_picture: WHOLE, light: [0.55, 0.85, 0.85, 0.55] }]]
  )

  def test_a_slowly_lit_near_wall
    %i[every_16_pixels every_pixel].each do |perspective|
      assert_lit_loop_draws_as_interpreter(shape: SLOWLY_LIT_WALL, lines: [{ perspective: perspective }],
                                           step: [0.02, 0.04], frames: 8)
    end
  end

  # Light the game adds to a near face's points reaches its pieces, shaded and flat.
  def test_light_the_game_adds_to_a_near_face
    lamp = [[2, 1, 0.3], [3, 2, -0.4], [5, 0, 1.5], [6, 3, 0.02]]
    %i[every_16_pixels every_pixel].each do |perspective|
      assert_lit_loop_draws_as_interpreter(shape: SLOWLY_LIT_WALL, lines: [{ perspective: perspective }],
                                           lamp: lamp, step: [0.02, 0.04], frames: 8)
    end
  end

  def test_a_lit_list_of_faces
    assert_lit_loop_draws_as_interpreter(listed: [24, 3, 2, 9, 14, 0, 30, 22, 17])
  end

  # A square ahead of a viewer at nought, whose corners are the last points of the place it is
  # added to.
  LAST_SQUARE = Ractor.make_shareable([[-0.5, 1.0, 6.0], [0.5, 1.0, 6.0], [0.5, 0.0, 6.0],
                                       [-0.5, 0.0, 6.0]])

  # A floor whose faces are far enough to go the fast way, straight in the left half of the
  # screen and in perspective in the right, so that each half reads a table of records of its own:
  # a change to one point's light is written into both. The last point's light changes on a pass
  # of its own.
  def test_light_written_into_each_table_of_records
    points, faces = self.class.floor(9, 9, 1.5)
    at = points.length
    square = { points: [at, at + 1, at + 2, at + 3], picture: :tile, on_picture: WHOLE,
               light: [0.2, 0.2, 0.2, 0.2] }
    lines = [{ window: [0, 0, 160, 240] },
             { perspective: :every_16_pixels, window: [160, 0, 320, 240] }]
    lamp = [[3, 16, 0.75], [5, at + 3, 1.0]]
    assert_lit_loop_draws_as_interpreter(shape: [points + LAST_SQUARE, faces + [square]],
                                         lines: lines, lamp: lamp, step: [0.0, 0.0], frames: 8)
  end

  # More faces than one list of drawing commands holds, a lit face's node and record being
  # longer than another's, every one and by a list of them.
  def test_more_lit_faces_than_one_list_holds
    [nil, (0...97).to_a.reverse].each do |listed|
      assert_lit_loop_draws_as_interpreter(size: [8, 12], listed: listed, frames: 5,
                                           lines: [{ both_sides: true }])
    end
  end

  # Light the game adds to points, more than full and below nought, changed over several passes and
  # left alone in between.
  def test_light_the_game_adds_to_points
    lamp = [[2, 7, 0.75], [2, 12, -0.6], [3, 22, 1.5], [5, 7, 0.0], [5, 35, -2.0], [6, 36, 0.3]]
    lines = [{ window: [0, 0, 160, 240] },
             { perspective: :every_16_pixels, window: [160, 0, 320, 240] }]
    assert_lit_loop_draws_as_interpreter(lines: lines, lamp: lamp, frames: 9)
  end

  # A game that takes items from the list its point lights are in moves them in its slots, which
  # the loop does not follow: the statements draw it.
  def test_a_game_that_takes_from_its_point_lights_is_drawn_by_statements
    program = self.class.game(lamp: [[1, 0, nil]]).program(console: :ps1)
    rules = PS1::PlaceFaces.new(program)

    refute(rules.lines.any? { |line| rules.takes?(line) })
  end

  # A floor face under a viewer whose near limit cuts its nearest row of pieces, the row's edge
  # behind the limit and so cut into fewer parts than the face. The processor fills those pieces,
  # with the light along that edge taken at the edge's own points as the other pieces have it.
  # The face is turned each way, so that each of its four sides is that edge in turn.
  NEAR_FLOOR = Ractor.make_shareable([[-1.0, -0.6, 0.9], [1.0, -0.6, 0.9], [1.0, -0.6, 3.0],
                                      [-1.0, -0.6, 3.0]])

  def test_light_on_the_pieces_the_near_limit_cuts
    lines = [{ perspective: :every_16_pixels, both_sides: true, near: 1.0 }]
    4.times do |turn|
      face = { points: [0, 1, 2, 3].rotate(turn), picture: :tile, on_picture: WHOLE,
               light: [1.0, 0.0, 0.6, 0.2] }
      assert_lit_loop_draws_as_interpreter(shape: [NEAR_FLOOR, [face]], lines: lines,
                                           step: [0.0, 0.0], frames: 3)
    end
  end

  # A colour rounded other than the interpreter rounds it is caught.
  class BrighterFill < PS1::PolygonFill
    def paint(screen, corners, area, picture, pixels, bordered: false)
      brighter = corners.map { |x, y, u, v, c| [x, y, u, v, c && (c + 4)] }
      super(screen, brighter, area, picture, pixels, bordered: bordered)
    end
  end

  def test_a_colour_a_step_out_is_caught
    program = self.class.game.program(console: :ps1)
    checked = PS1::CheckedRun.new.use_polygon_fill(BrighterFill.new)
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked.run(program, frames: 3)
    end

    assert_match(/picture differs/, error.message)
  end
end
