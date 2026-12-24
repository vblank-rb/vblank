# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_screen_line_in_game_loop"
require "scene_backdrop_beside_loop_games"

# The Advance cartridge of a game with a `screen` line in its game loop. The picture is held off,
# white, from a game's own `screen` line to the next gap between pictures, so a line the loop runs
# on every pass must not hold it off again. Each game halts, and the picture it stops on is
# compared with the interpreter's. What the games show is asked of every run in
# test/all/vblank/builder/test_screen_line_in_game_loop.rb.
class TestScreenLineInGameLoopCartridge < Minitest::Test
  include ScreenLineInGameLoopGames
  include SceneBackdropBesideLoopGames
  include Differential

  def test_a_tiled_line_in_the_loop_leaves_the_picture_on
    assert_same_picture(tiled_game)
  end

  def test_a_tiled_line_in_the_loop_with_a_backdrop_leaves_the_picture_on
    assert_same_picture(tiled_game(backdrop: :blue))
  end

  def test_a_line_under_a_test_or_in_a_repeat_leaves_the_picture_on
    assert_same_picture(under_a_test_game)
    assert_same_picture(in_a_repeat_game)
  end

  # A timer's statements are copies of those written, which no parent leads back to the loop from.
  def test_a_line_on_a_timer_leaves_the_picture_on
    assert_same_picture(on_every_third_pass_game)
    assert_same_picture(after_six_passes_game)
  end

  # A build refuses a `screen` line in a routine, of any kind (Checks::ScreenInsideScene). The
  # cartridge must not hold the picture off for one either.
  def test_a_line_in_a_routine_the_loop_runs_leaves_the_picture_on
    assert_same_picture(once_a_frame_game)
    assert_same_picture(each_pass_game)
    assert_same_picture(in_a_func_game)
  end

  def test_a_line_beside_scenes_that_name_the_same_screen_leaves_their_pictures_on
    assert_same_picture(screen_in_each_scene_game)
  end

  def test_a_painted_line_in_the_loop_leaves_the_picture_on
    assert_same_picture(painted_game)
  end

  # Nothing above the loop sets the screen up, so the cartridge must do it itself.
  def test_a_painted_line_that_is_the_game_s_only_screen_line_shows_its_picture
    assert_same_picture(painted_loop_line_game)
  end

  def test_a_tear_free_line_that_is_the_game_s_only_screen_line_shows_its_picture
    program = tear_free_loop_line_game

    assert_same_picture(program)
    assert VBlank::IR::Modes.resolve(program).any_buffered?, "the game is not tear-free"
  end

  # A timer's tick is no line of setup, so the cartridge must set the painted screen up itself.
  def test_a_painted_game_whose_only_screen_line_is_on_a_timer_s_tick_shows_its_picture
    assert_same_picture(painted_timer_line_game)
  end

  def test_a_line_that_names_another_backdrop_than_the_scene_s_leaves_the_sprite
    assert_same_picture(scene_backdrop_game(in_scene: :blue, in_loop: nil, last: 6))
    assert_same_picture(scene_backdrop_game(in_scene: nil, in_loop: :blue, last: 6))
  end

  # The first `screen` line the game runs is the scene's: what the scene draws is in none of the
  # pictures before the console shows it.
  def test_the_first_pictures_of_a_game_whose_first_screen_line_names_a_backdrop
    assert_backends_agree(first_scene_screen_game(draws: :sprite), frames: 1..8)
    assert_backends_agree(first_scene_screen_game(draws: :words), frames: 1..8)
    # A timer's line in the loop leaves the scene's the first for three passes.
    assert_backends_agree(scene_backdrop_game(in_scene: :blue, in_loop: nil, timer: 4), frames: 1..8)
    assert_backends_agree(scene_backdrop_game(in_scene: nil, in_loop: :blue, timer: 4), frames: 1..8)
  end

  # Each game halts on its sixth pass, and the console is given room to reach it.
  private def assert_same_picture(program)
    assert_backends_agree(program, frames: 6, console_frames: 36)
  end
end
