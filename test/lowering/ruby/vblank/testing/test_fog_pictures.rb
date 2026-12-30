# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# `backend_pictures` on a computer build with fog: the game played as the Advance is still no
# Advance cartridge, so the interpreter paints each pixel's own fog, as the build does, and not
# the Advance's one shade a face.
class TestFogPictures < Minitest::Test
  include CompiledGame
  include VBlank::Testing::Pictures

  def test_the_two_pictures_of_a_fogged_floor_agree
    program = compiled_game("MIST") do
      screen :bitmap, tear_free: true
      fog from: 4.0, to: 14.0, color: :blue
      place :floor do
        4.times do |row|
          far = 16.0 - (row * 3.5)
          [-4.0, 0.0].each do |left|
            face point(left, 0.0, far), point(left + 4.0, 0.0, far), point(left + 4.0, 0.0, far - 3.5),
                 point(left, 0.0, far - 3.5), color: :red
          end
        end
      end
      eye = viewer :eye, at: [0.0, 2.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye
      end
    end
    oracle, console, = backend_pictures(program, frames: 3, name: "MIST")

    assert_empty mismatched_pixels(oracle, console).first(5)
  end
end
