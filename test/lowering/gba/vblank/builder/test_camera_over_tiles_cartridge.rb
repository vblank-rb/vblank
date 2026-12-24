# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_camera_over_painted"

# The Advance cartridge of a game that paints one screen and draws another from tiles: the camera
# moves whichever is up, as on the interpreter. Each game halts, and the picture it stops on is
# compared.
class TestCameraOverTilesCartridge < Minitest::Test
  include CameraOverPaintedGames
  include Differential

  def test_the_camera_over_tiles_is_added_to_the_scroll
    assert_same_picture(field_after_title_game(passes: 7), halting_on: 8)
  end

  def test_the_camera_the_title_left_moves_the_tiles
    assert_same_picture(field_after_title_game(passes: 3), halting_on: 4)
  end

  def test_a_scene_that_loads_first_takes_the_camera_over
    assert_same_picture(field_after_title_game(passes: 5, loads_first: true), halting_on: 6)
  end

  def test_a_shake_of_the_tiles_puts_them_back
    assert_same_picture(shaken_field_game, halting_on: 13)
  end

  def test_a_shake_of_the_tiles_is_shown_while_it_runs
    assert_same_picture(shaken_field_game(frames: 20, passes: 5), halting_on: 6)
  end

  def test_a_painted_title_shows_the_camera_the_tiles_left
    assert_same_picture(title_again_game, halting_on: 8)
  end

  def test_a_painted_scene_with_no_screen_line_keeps_the_camera
    assert_same_picture(title_again_game(screen_line: false), halting_on: 8)
  end

  def test_a_painted_scene_that_loads_first_has_the_camera_as_it_takes_the_screen
    assert_same_picture(painted_loads_first_game, halting_on: 4)
  end

  def test_a_game_that_starts_on_tiles_shows_its_camera_on_both
    assert_same_picture(tiles_first_game(passes: 2), halting_on: 2)
    assert_same_picture(tiles_first_game(passes: 5), halting_on: 5)
  end

  def test_a_game_that_sets_up_a_tiled_screen_moves_both_kinds_with_the_camera
    assert_same_picture(tiled_setup_game(passes: 4), halting_on: 4)
    assert_same_picture(tiled_setup_game(passes: 8), halting_on: 8)
  end

  def test_a_background_scrolled_outside_every_scene_leaves_a_painted_screen_still
    assert_same_picture(shared_scroll_game(passes: 3), halting_on: 3)
    assert_same_picture(shared_scroll_game(passes: 6), halting_on: 6)
    assert_same_picture(shared_scroll_game(passes: 9), halting_on: 9)
  end

  # Each game halts on its +halting_on+th pass, and the console is given room to reach it.
  private def assert_same_picture(program, halting_on:)
    assert_backends_agree(program, frames: halting_on, console_frames: halting_on + 8)
  end
end
