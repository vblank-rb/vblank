# frozen_string_literal: true

require "test_helper"
require "scene_backdrop_beside_loop_games"

# A `screen` line in the game loop that names another backdrop than the scene's changes only the
# colour behind everything, so what is on the screen stays. A scene with a backdrop of its own is
# the Advance's to show: the Color keeps one backdrop for the game.
class TestScreenLineBesideSceneBackdrop < Minitest::Test
  include SceneBackdropBesideLoopGames

  RED = VBlank::Graphics::Color.rgb(31, 0, 0)
  BLUE = VBlank::Graphics::Color.rgb(0, 0, 31)

  def test_the_scene_s_sprite_stays_where_the_scene_names_a_backdrop
    assert_sprite_stays(scene_backdrop_game(in_scene: :blue, in_loop: nil), behind: BLUE)
  end

  def test_the_scene_s_sprite_stays_where_the_loop_s_line_names_a_backdrop
    assert_sprite_stays(scene_backdrop_game(in_scene: nil, in_loop: :blue), behind: 0)
  end

  # A timer's line changes the colour on one pass in four.
  def test_the_scene_s_sprite_stays_on_the_passes_a_timer_runs_the_line
    assert_sprite_stays(scene_backdrop_game(in_scene: :blue, in_loop: nil, timer: 4), behind: BLUE)
    assert_sprite_stays(scene_backdrop_game(in_scene: nil, in_loop: :blue, timer: 4), behind: 0)
  end

  # Where the scene's `screen` line is the first the game runs, the picture it runs in shows the
  # backdrop alone, as the console's does.
  def test_the_scene_s_sprite_and_words_show_from_the_picture_after_the_first_screen_line
    %i[sprite words].each do |draws|
      program = first_scene_screen_game(draws: draws)

      assert_equal 0, red_pixels(program, frames: 1), "#{draws} in the first picture"
      (2..4).each { |frames| assert_operator red_pixels(program, frames: frames), :>, 0, "#{draws}, frame #{frames}" }
    end
  end

  private def red_pixels(program, frames:)
    screen = game_player.run(program, frames: frames).screen
    (0...48).sum { |x| (0...24).count { |y| screen.pixel(x, y) == RED } }
  end

  private def assert_sprite_stays(program, behind:)
    (2..9).each do |frames|
      screen = game_player.run(program, frames: frames).screen

      assert_equal RED, screen.pixel(22, 12), "the sprite on frame #{frames}"
      assert_equal behind, screen.pixel(100, 100), "the backdrop on frame #{frames}"
    end
  end
end
