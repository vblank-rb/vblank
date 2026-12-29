# frozen_string_literal: true

require "test_helper"

# The PlayStation's own loop for a turned shape (PS1::Lowering::PlaceTurning) leaves the numbers
# the statements leave (IR::PlaceDrawing#stance_statements). The checked run compares every
# variable and every pixel with the interpreter's after each pass.
class TestPS1PlaceTurning < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Passes enough to turn the shapes through most of the way round.
  FRAMES = 40

  # Odd angles and odd spots leave a remainder in every product, so a sum rounded any other way
  # comes to another number.
  def test_shapes_turned_by_odd_angles_are_moved_as_the_statements_say
    game = VBlank.game("TURNING", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:crate) { box size: 1.3, color: :orange }
      place(:coin) { disc radius: 0.55, height: 0.3, color: :red }
      eye = viewer :eye, at: [0.3, 1.7, -4.2]
      eye.look_at [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      game_loop do
        spin.turn :left, by: 11
        spin.turn :up, by: 7
        clear_screen :black
        draw_place :crate, seen_by: eye, at: [-0.93, 0.21, 0.37], facing: spin.facing
        draw_place :coin, seen_by: eye, at: [1.07, -0.13, -0.29], facing: spin.facing
        draw_place :coin, seen_by: eye, at: [0.11, -0.81, 0.53], facing: spin.facing, sorted: false
      end
    end

    PS1::CheckedRun.new.run(game.program(console: :ps1), frames: FRAMES)
  end
end
