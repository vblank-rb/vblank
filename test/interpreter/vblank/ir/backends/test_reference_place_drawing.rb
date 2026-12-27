# frozen_string_literal: true

require "test_helper"
require "place_games"

# A console draws a place its own way by handing the interpreter a drawer
# (Reference#draw_places_with): each `draw_place` line the drawer takes then gives it everything
# the line asks for, worked out as it runs, in place of the calls that draw the faces.
class TestReferencePlaceDrawing < Minitest::Test
  # A drawer that keeps what it is handed and paints nothing, taking every line unless told not to.
  class Recorder
    attr_reader :requests

    def initialize(takes: true)
      @takes = takes
      @requests = []
    end

    def takes?(_line) = @takes
    def draw_place(_screen, request) = @requests << request
  end

  ONE = 1 << 16 # one whole, as a fraction with sixteen bits
  HALF = ONE / 2

  # One white square two wholes ahead of a viewer at [0.5, 0.0, 0.0], drawn inside part of the
  # screen through a window, moved to a spot and rolled a quarter turn, lit, with a list of faces to
  # draw.
  GAME = VBlank.game("REQUEST", consoles: %i[gba ps1]) do
    screen :bitmap, tear_free: true
    image :tile, width: 8, height: 8, data: PlaceGames::TILE
    shading :dusk, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
    place :wall, shading: :dusk do
      face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
           picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
    end
    listed = list :listed, capacity: 4
    listed << 0
    eye = viewer :eye, at: [0.5, 0.0, 0.0]
    left = var :left, 30
    game_loop do
      clear_screen :black
      inside 20, 10, 200, 100 do
        draw_place :wall, seen_by: eye, at: [0.0, 0.0, 0.5], faces: listed, window: [left, 0, 300, 90],
                          facing: { right: [0, 1, 0], up: [-1, 0, 0], ahead: [0, 0, 1] },
                          perspective: :every_8_pixels, near: 0.5, view_angle: 90, both_sides: true
      end
    end
  end

  def request
    recorder = Recorder.new
    VBlank::IR::Backends::Reference.new.draw_places_with(recorder).run(GAME.program(console: :ps1), frames: 2)
    recorder.requests.last
  end

  def test_the_view_is_the_area_the_line_is_inside
    view = request.view

    # 200 wide and 100 high from (20, 10), in sixteenths of a pixel: the middle at (120, 60), and a
    # view 90 degrees across has its focal length at half its width, 100 pixels.
    assert_equal [20, 10, 220, 110], [view.left, view.top, view.right, view.bottom]
    assert_equal [1920, 960, 1600], [view.middle_x, view.middle_y, view.focal]
    assert_equal [HALF, 1, 8, 1], [view.near, view.both_sides, view.perspective, view.lit]
  end

  def test_the_viewer_and_the_stance_are_numbers_as_the_line_ran
    asked = request

    assert_equal [HALF, 0, 0], asked.viewer.spot
    assert_equal [[ONE, 0, 0], [0, ONE, 0], [0, 0, ONE]], asked.viewer.arrows
    assert_equal [0, 0, HALF], asked.stance.spot
    assert_equal [[0, ONE, 0], [-ONE, 0, 0], [0, 0, ONE]], asked.stance.arrows
  end

  # The window's edges are held inside the view's, as a face is clipped to them.
  def test_the_window_is_held_inside_the_view
    assert_equal [30, 10, 220, 90], request.clip
  end

  def test_the_place_is_its_tables_its_lists_and_its_pictures
    asked = request

    assert_equal [-ONE, ONE, 2 * ONE], asked.points.first(3)
    assert_equal 12, asked.points.length
    assert_equal VBlank::IR::PlaceDrawing::FACE_STRIDE, asked.faces.length
    assert_equal [0], asked.face_list
    assert_nil asked.faces_used
    assert_equal [0], asked.slots
    assert_equal [0, 0, 0, 0], asked.point_lights, "a shaded place keeps a light for each point"
    assert_equal [[8, 8]], asked.pictures.map { |bitmap, _pixels| [bitmap.width, bitmap.height] }
    assert_equal 128, asked.pictures.first.last.bytesize
    refute_nil asked.shading
  end

  def test_the_faces_of_a_line_the_drawer_takes_are_left_to_it
    ran = VBlank::IR::Backends::Reference.new.draw_places_with(Recorder.new)
                                          .run(GAME.program(console: :ps1), frames: 2)

    assert_equal VBlank::Testing.shown(:black), ran.screen.pixel(120, 60)
  end

  def test_a_line_the_drawer_does_not_take_is_drawn_by_its_statements
    recorder = Recorder.new(takes: false)
    interpreter = VBlank::IR::Backends::Reference.new.draw_places_with(recorder)
    ran = interpreter.run(GAME.program(console: :ps1), frames: 2)

    assert_empty recorder.requests
    refute_equal VBlank::Testing.shown(:black), ran.screen.pixel(120, 60)
  end

  # A shape put wholly behind the viewer is passed over by the line's own statements.
  def test_a_shape_out_of_view_is_not_handed_to_the_drawer
    recorder = Recorder.new
    behind = VBlank.game("BEHIND", consoles: %i[gba ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      place :wall do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0),
             point(-1.0, -1.0, 0.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop { draw_place :wall, seen_by: eye, at: [0.0, 0.0, -9.0] }
    end
    interpreter = VBlank::IR::Backends::Reference.new.draw_places_with(recorder)
    interpreter.run(behind.program(console: :ps1), frames: 2)

    assert_empty recorder.requests
  end

  def test_without_a_drawer_the_statements_draw_the_place
    ran = VBlank::IR::Backends::Reference.new.run(GAME.program(console: :ps1), frames: 2)

    refute_equal VBlank::Testing.shown(:black), ran.screen.pixel(120, 60)
  end

  # A line that sets nothing: no stance, no list, the view's own edges, drawn unlit.
  def test_a_plain_line_asks_for_the_whole_screen_and_no_stance
    recorder = Recorder.new
    VBlank::IR::Backends::Reference.new.draw_places_with(recorder).run(PlaceGames.square, frames: 1)
    asked = recorder.requests.last

    assert_nil asked.stance
    assert_nil asked.face_list
    assert_nil asked.shading
    assert_nil asked.point_lights
    assert_equal [0, 0, 240, 160], asked.clip
    assert_equal 0, asked.view.lit
  end
end
