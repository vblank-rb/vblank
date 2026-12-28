# frozen_string_literal: true

require "test_helper"

# A game whose every `screen` line is at the top of a scene, with none above the game loop, is on
# the screen it starts on all the same. The interpreter always drew such a game; the cartridge has
# to switch the screen on as it starts, or the console shows black for the whole run.
class TestScreenOnlyInScenes < Minitest::Test
  include VBlank::Testing::Pictures

  # Past the change of scene on pass 4, on every console's line-up.
  FRAMES = 8

  # A game with two kinds of screen starts in a different number of frames on each, so
  # +two_kinds+ lines its picture up by the passes the console counted.
  private def assert_draws_what_the_game_means(two_kinds: false, &game)
    program = VBlank.game("INSCENES", consoles: [game_console], &game).program(console: game_console)

    two_kinds ? assert_backends_agree_by_passes(program, frame: FRAMES) : assert_backends_agree(program, frames: FRAMES)
    assert_equal VBlank::Graphics::Color.resolve(:blue), game_player.run(program, frames: 2).screen.pixel(100, 20),
                 "the game's first screen is not the blue one"
  end

  def test_painted_scenes_with_no_screen_line_outside_them_are_seen
    assert_draws_what_the_game_means do
      pass = 0
      mode = 0
      scene(:sea) do
        screen :bitmap
        clear_screen :blue
      end
      scene(:fire) do
        screen :bitmap
        clear_screen :red
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        case mode
        when 0 then call :sea
        when 1 then call :fire
        end
      end
    end
  end

  def test_one_painted_scene_alone_is_seen
    assert_draws_what_the_game_means do
      scene(:sea) do
        screen :bitmap
        clear_screen :blue
      end
      mode = :sea
      game_loop { call mode }
    end
  end

  def test_a_painted_scene_called_above_the_game_loop_is_seen
    assert_draws_what_the_game_means do
      scene(:sea) do
        screen :bitmap
        clear_screen :blue
      end
      mode = :sea
      call mode
      game_loop { call mode }
    end
  end

  def test_tear_free_scenes_with_no_screen_line_outside_them_are_seen
    assert_draws_what_the_game_means do
      scene(:sea) do
        screen :bitmap, tear_free: true
        clear_screen :blue
      end
      mode = :sea
      game_loop { call mode }
    end
  end

  def test_a_painted_scene_that_only_shows_a_sprite_is_seen
    program = VBlank.game("INSCENES", consoles: [game_console]) do
      image(:block, "#" => :blue) { (["#" * 16] * 16).join("\n") }
      scene(:sea) do
        screen :bitmap
        sprite :block, at: [92, 12], facing: { still: :block }, over_picture: true
      end
      mode = :sea
      game_loop { call mode }
    end.program(console: game_console)

    assert_backends_agree(program, frames: FRAMES)
  end

  def test_a_painted_scene_before_a_tiled_one_is_seen
    assert_draws_what_the_game_means(two_kinds: true) do
      image(:block, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :bricks, { "#" => :block }
      pass = 0
      mode = 0
      scene(:sea) do
        screen :bitmap
        clear_screen :blue
      end
      scene(:wall) do
        screen :tiled
        background :bricks_up, tiles: :bricks, map: ["#" * 30] * 20
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        case mode
        when 0 then call :sea
        when 1 then call :wall
        end
      end
    end
  end

  def test_a_tiled_scene_before_a_painted_one_is_seen
    assert_draws_what_the_game_means(two_kinds: true) do
      image(:block, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :bricks, { "#" => :block }
      pass = 0
      mode = 0
      scene(:wall) do
        screen :tiled
        background :bricks_up, tiles: :bricks, map: ["#" * 30] * 20
      end
      scene(:fire) do
        screen :bitmap
        clear_screen :red
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        case mode
        when 0 then call :wall
        when 1 then call :fire
        end
      end
    end
  end
end
