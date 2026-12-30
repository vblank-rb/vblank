# frozen_string_literal: true

require "test_helper"

# The PlayStation's own loops for a turned shape (PS1::Lowering::PlaceTurning) leave the numbers
# the statements leave (IR::PlaceDrawing#stance_statements, IR::ShapeLight#slot_statements and
# #point_statements), and the faces of a lit shape are coloured again where that light changes.
# The checked run compares the variables, the lists and every pixel with the interpreter's after
# each pass.
class TestPS1PlaceTurning < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Passes enough to turn the shapes through most of the way round, and to light sides at the
  # few amounts that are on the edge between two steps, where a sum one out changes the step.
  FRAMES = 90

  # Odd angles and odd spots leave a remainder in every product, so a sum rounded any other way
  # comes to another number.
  #
  # Each place has two colors, their pictures for the steps of light one after the other, so a step
  # past a color's last shows. Arrows longer than one put a side's light past the most and the
  # least it can be, and arrows thirty long put the way to the light past what the maths chip holds.
  # The game keeps those lengths, which the build cannot refuse: it refuses written arrows that
  # are not of length one.
  def test_shapes_turned_by_odd_angles_are_moved_and_lit_as_the_statements_say
    game = VBlank.game("TURNING", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:crate) do
        box size: 1.3, color: :orange
        box size: 0.4, at: [0.0, 1.0, 0.0], color: :green
      end
      place(:coin) do
        disc radius: 0.55, height: 0.3, color: :red
        box size: 0.3, at: [0.0, 0.5, 0.0], color: :blue
      end
      eye = viewer :eye, at: [0.3, 1.7, -4.2]
      eye.look_at [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      long = 2.5
      tall = 30.0
      game_loop do
        long += 0.1
        tall += 0.01
        spin.turn :left, by: 11
        spin.turn :up, by: 7
        clear_screen :black
        draw_place :crate, seen_by: eye, at: [-0.93, 0.21, 0.37], facing: spin.facing
        draw_place :coin, seen_by: eye, at: [1.07, -0.13, -0.29], facing: spin.facing
        draw_place :coin, seen_by: eye, at: [0.11, -0.81, 0.53], facing: spin.facing, sorted: false
        draw_place :coin, seen_by: eye, at: [-0.57, -0.73, 0.19],
                          facing: { right: [long, 0, 0], up: [0, long, 0], ahead: [0, 0, long] }
        draw_place :coin, seen_by: eye, at: [2.11, 0.87, 9.0],
                          facing: { right: [1, 0, 0], up: [0, tall, 0], ahead: [0, 0, 1] }
      end
    end

    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: FRAMES)
  end

  # Grays from white down to nearly black, and for each of thirty-two levels of light where each
  # of them goes.
  GRAYS = Ractor.make_shareable([31, 23, 15, 7].map { |gray| gray * 0x421 })
  GRAY_LEVELS = Ractor.make_shareable((0...32).map { |level| (0..3).map { |place| [place + ((31 - level) / 8), 3].min } })
  private_constant :GRAYS, :GRAY_LEVELS

  # Under a shading each corner is lit by itself. The ball looks 62 ways and the box six, one a
  # whole number of the threes the chip lights at a time and one not. Grays for the sunlight set
  # how bright the brightest and the darkest side are, and arrows longer than one reach past both.
  def test_shaded_shapes_turned_by_odd_angles_are_lit_as_the_statements_say
    game = VBlank.game("TURNING SHADED", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      sunlight from: [2, 5, -3], color: rgb(27, 27, 27), everywhere: rgb(5, 5, 5)
      shading :fade, colors: GRAYS, levels: GRAY_LEVELS
      place(:ball, shading: :fade) { ball radius: 0.7, color: :white }
      place(:crate, shading: :fade) do
        box size: 0.9, color: :white
        disc radius: 0.35, height: 0.3, at: [0.0, 0.6, 0.0], color: :white
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      long = 0.5
      game_loop do
        long += 0.04
        spin.turn :left, by: 11
        spin.turn :up, by: 7
        clear_screen :black
        draw_place :ball, seen_by: eye, at: [-1.1, 0.4, 0.0], facing: spin.facing
        draw_place :crate, seen_by: eye, at: [1.1, -0.3, 0.0], facing: spin.facing
        draw_place :crate, seen_by: eye, at: [0.0, -1.0, 0.5], sorted: false,
                           facing: { right: [long, 0, 0], up: [0, long, 0], ahead: [0, 0, long] }
      end
    end

    checked_run_of_loop_lines(game, frames: 40)
  end

  private def checked_run_of_loop_lines(game, frames:)
    program = game.program(console: :ps1)
    faces = PS1::PlaceFaces.new(program)

    assert_empty faces.lines.reject { |line| faces.takes?(line) }, "the maths chip's loop draws every line"
    PS1::CheckedRun.new.run(program, frames: frames)
  end
end
