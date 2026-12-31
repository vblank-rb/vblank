# frozen_string_literal: true

require "test_helper"
require "white_room_light_games"

# A light whose shape reads `frames_since_power_on`, a number no line of the game writes: the
# screen moves it on, and the light moves with it. This file gives the edge in numbers.
# That every backend draws the same light, frame by frame, is in
# test/console/gba/vblank/builder/test_light_reads_frame_count_on_the_advance.rb, since a Game Boy
# Color's hardware has no light.
class TestLightReadsFrameCountInterpreter < Minitest::Test
  include WhiteRoomLightGames

  private def lit_room(&rest)
    VBlank.game("COUNT", consoles: %i[gba], &lit_room_block(&rest)).program(console: :gba)
  end

  # The first column past the lit part of line 80, on each of +frames+.
  private def right_edges(program, frames)
    frames.map do |frame|
      screen = Reference.new.run(program, frames: frame).screen
      (0...240).select { |x| screen.pixel(x, 80) == Color.resolve(:white) }.max + 1
    end
  end

  # The picture shown after a number of frames is lit for that count.
  def test_the_edge_moves_a_pixel_a_frame
    program = lit_room do |light|
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      game_loop {}
    end

    assert_equal (101..112).to_a, right_edges(program, 1..12)
  end

  # The count is no variable of the shape's own, so the rest of the game can read it as well.
  def test_the_game_reads_the_count_beside_a_shape_that_does
    program = lit_room do |light|
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      now = 0
      game_loop { now = frames_since_power_on }
    end

    assert_equal (103..106).to_a, right_edges(program, 3..6)
  end
end
