# frozen_string_literal: true

require "test_helper"

# A `screen` line in the game loop that gives the screen already up is allowed, and changes nothing
# but what it names. One of another kind is refused
# (test/all/vblank/ir/guardrails/test_ir_guardrail_screen_inside_scene.rb).
module ScreenLineInGameLoopGames
  private def program(&block)
    VBlank.game("LOOPLINE", consoles: [game_console], &block).program(console: game_console)
  end

  # A red square that is a sprite, on a tiled screen the loop asks for again on every pass.
  private def tiled_game(backdrop: nil)
    program do
      backdrop ? screen(:tiled, backdrop: backdrop) : screen(:tiled)
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        backdrop ? screen(:tiled, backdrop: backdrop) : screen(:tiled)
        sprite :hero, at: [20, 10]
        pass += 1
        halt if pass >= 6
      end
    end
  end

  # A painted game whose only `screen` line is in what a timer runs on each tick. That is no line
  # of setup, so the game is on the screen a game has when it names none.
  private def painted_timer_line_game
    program do
      tick = timer :tick, per_second: 1
      tick.on_tick { screen :bitmap }
      pass = var :pass, 0
      fill_rect 10, 10, 20, 20, :red
      game_loop do
        pass += 1
        halt if pass >= 6
      end
    end
  end

  # The line reached by each road a pass runs a statement by. Each runs it on the sixth pass, the
  # one the game halts on.

  private def under_a_test_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        screen :tiled if pass >= 1
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def in_a_repeat_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        repeat(2) { screen :tiled }
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def on_every_third_pass_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        every(3) { screen :tiled }
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def after_six_passes_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        after(6) { screen :tiled }
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def once_a_frame_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        once_a_frame { screen :tiled }
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def each_pass_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      game_loop do
        pass += 1
        each_pass { screen :tiled }
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  private def in_a_func_game
    program do
      screen :tiled
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      func(:ask) { screen :tiled }
      game_loop do
        pass += 1
        call :ask
        sprite :hero, at: [20, 10]
        halt if pass >= 6
      end
    end
  end

  # No `screen` line above the loop: each scene names its own, and the loop's line is the same.
  private def screen_in_each_scene_game
    program do
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = var :pass, 0
      scene(:title) do
        screen :tiled
        sprite :hero, at: [20, 10]
      end
      scene(:play) do
        screen :tiled
        sprite :hero, at: [40, 10]
      end
      state = 0
      game_loop do
        screen :tiled
        call({ 0 => :title, 1 => :play }, number: state)
        pass += 1
        state = 1 if pass >= 3
        halt if pass >= 6
      end
    end
  end

  private def painted_game
    program do
      screen :bitmap
      pass = var :pass, 0
      game_loop do
        screen :bitmap
        clear_screen :green
        pass += 1
        halt if pass >= 6
      end
    end
  end

  # With no `screen` line above the loop, the game's screen is the one it starts on.
  private def painted_loop_line_game
    program do
      pass = var :pass, 0
      game_loop do
        screen :bitmap
        clear_screen :green
        pass += 1
        halt if pass >= 6
      end
    end
  end

  # The loop's line is the only `screen` line of the game, so it is what makes the screen tear-free.
  private def tear_free_loop_line_game
    program do
      pass = var :pass, 0
      game_loop do
        screen :bitmap, tear_free: true
        clear_screen :green
        pass += 1
        halt if pass >= 6
      end
    end
  end
end

class TestScreenLineInGameLoop < Minitest::Test
  include ScreenLineInGameLoopGames

  RED = VBlank::Graphics::Color.resolve(:red)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  def test_a_tiled_line_in_the_loop_keeps_the_picture
    screen = game_player.run(tiled_game).screen

    assert_equal [RED, BLACK], [screen.pixel(22, 12), screen.pixel(100, 100)]
  end

  def test_a_tiled_line_in_the_loop_with_the_game_s_backdrop_keeps_the_picture
    screen = game_player.run(tiled_game(backdrop: :blue)).screen

    assert_equal [RED, BLUE], [screen.pixel(22, 12), screen.pixel(100, 100)]
  end

  def test_a_tiled_line_under_a_test_a_repeat_or_a_timer_keeps_the_picture
    [under_a_test_game, in_a_repeat_game, on_every_third_pass_game, after_six_passes_game].each do |road|
      screen = game_player.run(road).screen

      assert_equal [RED, BLACK], [screen.pixel(22, 12), screen.pixel(100, 100)]
    end
  end

  def test_a_line_in_the_loop_beside_scenes_that_name_the_same_screen_keeps_their_pictures
    screen = game_player.run(screen_in_each_scene_game).screen

    assert_equal [RED, BLACK], [screen.pixel(42, 12), screen.pixel(22, 12)]
  end

  def test_a_painted_line_in_the_loop_keeps_the_picture
    assert_equal GREEN, game_player.run(painted_game).screen.pixel(100, 100)
  end

  def test_a_painted_line_that_is_the_only_screen_line_shows_its_picture
    assert_equal GREEN, game_player.run(painted_loop_line_game).screen.pixel(100, 100)
  end

  def test_a_tear_free_line_that_is_the_only_screen_line_shows_its_picture
    assert_equal GREEN, game_player.run(tear_free_loop_line_game).screen.pixel(100, 100)
  end
end
