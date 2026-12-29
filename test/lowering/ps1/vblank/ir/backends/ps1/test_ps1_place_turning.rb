# frozen_string_literal: true

require "test_helper"

# The PlayStation's own loops for a turned shape (PS1::Lowering::PlaceTurning) leave the numbers
# the statements leave (IR::PlaceDrawing#stance_statements, IR::ShapeLight#slot_statements). The
# checked run compares the variables, the lists and every pixel with the interpreter's after each
# pass.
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
end
