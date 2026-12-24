# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_camera_over_painted"

# The camera in a game with a tiled screen and a turning one, which only the Advance shows. The
# turning screen moves a window over its picture, sprites and all, so the camera must not be taken
# off a sprite's place there a second time.
class TestCameraOverTurningScreenOnTheAdvance < Minitest::Test
  include CameraOverPaintedGames

  GREEN = VBlank::Graphics::Color.resolve(:green)

  def test_a_sprite_on_a_turning_screen_moves_with_the_camera_once
    assert_sprite_left_edge(game_player.run(turning_screen_game(passes: 6)))
  end

  def test_the_same_sprite_moves_with_the_camera_over_tiles
    assert_sprite_left_edge(game_player.run(turning_screen_game(passes: 2)))
  end

  # The sprite at (80, 60), seen from a camera at (12, 8).
  private def assert_sprite_left_edge(run)
    refute_equal GREEN, run.screen.pixel(67, 52)
    assert_equal GREEN, run.screen.pixel(68, 52)
    assert_equal GREEN, run.screen.pixel(75, 59)
    refute_equal GREEN, run.screen.pixel(76, 52)
  end
end
