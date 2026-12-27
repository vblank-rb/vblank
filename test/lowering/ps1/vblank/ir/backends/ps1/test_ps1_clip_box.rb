# frozen_string_literal: true

require "test_helper"
require "place_games"
require "ractor_workers"

# A face past the screen's edges cut to a clip box wider than the screen (PS1::FacePieces,
# Runtime::Faces): the box, the window the drawing area holds it to, and what is added to each
# corner's y are three things, and today's callers give the screen for the box. The build is told
# another box here, and the interpreter's side the same one, so the chip in the emulator draws what
# the model says for it, every pixel.
class TestPS1ClipBox < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands a method of the runtime in for another while it builds

  PS1 = VBlank::IR::Backends::PS1

  # Past the screen on every side, as far as the chip can draw a triangle across.
  WIDE_BOX = [-352, -136, 671, 375].freeze

  # Walls and a floor that run off every side of the screen, the floor on past the wide box, seen by
  # a viewer turning a little each pass so their edges cross the screen's at many places. A square
  # far behind the viewer makes the place too big for the maths chip's loop, which has a box of
  # its own, so these go the slower way.
  def self.overhanging_faces(perspective)
    VBlank.game("CLIP BOX", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      passes = 0
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      whole = [[0, 0], [8, 0], [8, 8], [0, 8]]
      place :room do
        face point(-3.1, 1.9, 2.0), point(-0.3, 1.7, 2.3), point(-0.4, -0.2, 2.3), point(-2.9, -0.1, 2.0),
             picture: :tile, on_picture: whole
        face point(0.2, 0.4, 2.4), point(3.4, 0.6, 1.9), point(3.2, -1.9, 1.9), point(0.1, -1.7, 2.4),
             picture: :tile, on_picture: whole
        face point(-1.0, -1.0, 3.0), point(1.0, -1.0, 3.0), point(1.0, -1.0, -1.0), point(-1.0, -1.0, -1.0),
             picture: :tile, on_picture: whole
        face point(-1.0, 1.0, -300.0), point(1.0, 1.0, -300.0), point(1.0, -1.0, -300.0),
             point(-1.0, -1.0, -300.0), picture: :tile, on_picture: whole
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        passes += 1
        eye.turn :left, by: 3.7
        clear_screen :black
        draw_place :room, seen_by: eye, perspective: perspective
      end
    end.program(console: :ps1)
  end

  def test_faces_past_the_screen_are_cut_to_the_box_the_build_is_given
    %i[none every_8_pixels].each do |perspective|
      building_with_wide_box do
        run = PS1::CheckedRun.new.use_polygon_fill(PS1::PolygonFill.new, clip_box: WIDE_BOX)

        assert_equal 6, run.run(self.class.overhanging_faces(perspective), frames: 6)[:passes]
      end
    end
  end

  # ...and the box is in the pictures: with the interpreter's side still cutting to the screen, the
  # run finds them apart, so the test above fails a build that does not take the box.
  def test_a_cartridge_cut_to_another_box_than_the_interpreters_is_caught
    building_with_wide_box do
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        PS1::CheckedRun.new.run(self.class.overhanging_faces(:none), frames: 6)
      end

      assert_match "picture", error.message
    end
  end

  private def building_with_wide_box(&)
    while_swapped(PS1::Runtime::Faces, :clip_box, Ractor.shareable_proc { WIDE_BOX }, &)
  end
end
