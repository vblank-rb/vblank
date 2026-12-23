# frozen_string_literal: true

require "test_helper"

# Games that move the camera over a painted screen: the window shows the picture from somewhere
# else, black past its edges, while what was painted stays where it was. Each game steps the camera
# through a list of places, a pass each, and a run that checks every pass against the interpreter
# sees each one.
module CameraOverPaintedGames
  include SharedConstants

  # Each place the camera visits, [x, y], in turn: each way, both ways at once, and back to where it
  # started, twice, so a picture painted while the camera was away is shown from where it was drawn.
  PLACES = [[0, 0], [12, 0], [-12, 0], [0, 9], [0, -9], [0, 0], [0, 0], [7, -5], [-33, 21], [0, 0], [3, 4]].freeze

  private def program(&block)
    VBlank.game("CAMERA", consoles: [game_console], &block).program(console: game_console)
  end

  # Blocks of colour, painted once before the loop, and the camera stepped through PLACES. With
  # +tear_free+ the two pages are each painted again every pass.
  private def blocks_game(passes:, tear_free: false)
    places = PLACES
    program do
      screen :bitmap, tear_free: tear_free
      at_x = table :at_x, places.map(&:first)
      at_y = table :at_y, places.map(&:last)
      paint = proc do
        clear_screen :blue
        fill_rect 0, 0, 20, 12, :red
        fill_rect 100, 70, 40, 20, :green
        fill_rect screen_width - 16, screen_height - 10, 16, 10, :white
      end
      paint.call
      pass = var :pass, 0
      game_loop do
        paint.call if tear_free
        camera at_x[pass], at_y[pass]
        pass += 1
        halt if pass >= passes
      end
    end
  end

  # The camera moves while the game paints on, a pixel at a time, so what is shown is the picture as
  # it now stands, from where the camera is.
  private def growing_game(passes:, tear_free:)
    program do
      screen :bitmap, tear_free: tear_free
      clear_screen :gray
      pass = var :pass, 0
      game_loop do
        fill_rect pass * 6, 30, 4, 4, :red
        camera pass - 4, 0
        camera 0, 0 if pass >= 9
        pass += 1
        halt if pass >= passes
      end
    end
  end
end

class TestCameraOverPainted < Minitest::Test
  include CameraOverPaintedGames

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  # The camera at (-33, 21): what was painted at (x, y) shows at (x + 33, y - 21), and the screen is
  # black where the picture is not.
  def test_the_picture_shows_moved_each_way_and_black_past_its_edges
    i = game_player.run(blocks_game(passes: PLACES.index([-33, 21]) + 1))

    assert_equal GREEN, i.screen.pixel(133, 49), "the green block's corner, moved right and up"
    assert_equal BLUE, i.screen.pixel(132, 49)
    assert_equal BLACK, i.screen.pixel(32, 0), "left of the picture's left edge"
    assert_equal BLUE, i.screen.pixel(33, 0), "the picture's own corner was painted over by nothing there"
    assert_equal BLACK, i.screen.pixel(100, i.screen.height - 21), "below the picture's bottom edge"
  end

  def test_back_at_the_start_the_picture_is_where_it_was_painted
    i = game_player.run(blocks_game(passes: PLACES.index([3, 4])))

    assert_equal RED, i.screen.pixel(0, 0)
    assert_equal GREEN, i.screen.pixel(100, 70)
  end

  def test_a_tear_free_screen_moves_the_same_way
    i = game_player.run(blocks_game(passes: PLACES.length, tear_free: true))

    assert_equal GREEN, i.screen.pixel(97, 66), "the camera at (3, 4)"
  end

  def test_what_is_painted_while_the_camera_moves_shows_once_it_is_back
    [false, true].each do |tear_free|
      i = game_player.run(growing_game(passes: 12, tear_free: tear_free))

      assert_equal RED, i.screen.pixel(60, 30), "a square painted while the camera was away, tear_free: #{tear_free}"
    end
  end

  # A game with no game loop: the camera moves the picture as it stops. On a console that keeps two
  # pages a tear-free screen's painting was never shown, so it stops on the black page, moved or
  # not.
  def test_a_game_that_halts_shows_its_camera
    two_pages = VBlank::Console.described(game_console).painted_pages == 2
    [false, true].each do |tear_free|
      above, on = tear_free && two_pages ? [BLACK, BLACK] : [BLUE, RED]
      prog = program do
        screen :bitmap, tear_free: tear_free
        clear_screen :blue
        fill_rect 100, 70, 40, 20, :red
        camera(-8, 6)
        halt
      end
      i = game_player.run(prog)

      assert_equal above, i.screen.pixel(107, 64), "tear_free: #{tear_free}"
      assert_equal on, i.screen.pixel(108, 64), "tear_free: #{tear_free}"
    end
  end

  # A fade reaches the whole screen, the part past the picture's edges with it.
  def test_a_fade_reaches_past_the_pictures_edges
    prog = program do
      screen :bitmap
      clear_screen :blue
      fill_rect 100, 70, 40, 20, :red
      pass = var :pass, 0
      game_loop do
        fade :white, pass * 20
        camera pass * 9, -7
        pass += 1
        halt if pass >= 5
      end
    end
    i = game_player.run(prog)

    past_right = i.screen.pixel(i.screen.width - 1, 100)
    assert_equal past_right, i.screen.pixel(0, 0), "past the right edge and past the top, faded the same"
    refute_equal BLACK, i.screen.pixel(0, 0)
  end

  # Sprites over the picture are not part of it: they stay where they are on the screen.
  def test_a_sprite_over_the_picture_does_not_move_with_the_camera
    prog = program do
      screen :bitmap
      clear_screen :blue
      fill_rect 40, 40, 16, 16, :red
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      sprite :hero, at: [80, 60], over_picture: true
      pass = var :pass, 0
      game_loop do
        camera pass * 5, pass * 3
        pass += 1
        halt if pass >= 5
      end
    end
    i = game_player.run(prog)

    assert_equal GREEN, i.screen.pixel(80, 60)
  end

  # A shake of a painted screen: the picture moves and comes back.
  def test_a_shake_of_a_tear_free_screen_puts_the_picture_back
    prog = program do
      screen :bitmap, tear_free: true
      pass = var :pass, 0
      game_loop do
        clear_screen :blue
        fill_rect 100, 70, 40, 20, :red
        pass += 1
        shake_screen intensity: 5, frames: 3 if pass == 2
        halt if pass >= 9
      end
    end
    i = game_player.run(prog)

    assert_equal RED, i.screen.pixel(100, 70)
    assert_equal BLUE, i.screen.pixel(99, 70)
  end
  # A timer's handler paints on the page after the pass's, and the camera that begins to move takes
  # the picture from the pass's own page.
  def test_a_timers_painting_on_a_tear_free_screen_comes_with_the_camera
    prog = program do
      screen :bitmap, tear_free: true
      at = var :at, 0
      beat = timer :beat, per_second: 20
      beat.on_tick do
        fill_rect at * 8, 50, 6, 6, :green
        at += 1
      end
      pass = var :pass, 0
      game_loop do
        clear_screen :blue
        fill_rect 100, 70, 40, 20, :red
        camera pass - 6, 0 if pass >= 6
        camera 0, 0 if pass >= 20
        pass += 1
        halt if pass >= 30
      end
    end

    game_player.run(prog)
  end

  # A game that shows a screen drawn from tiles beside a painted one: the camera moves either.
  def test_the_camera_moves_a_screen_drawn_from_tiles_beside_a_painted_one
    prog = program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
        camera pass, -pass
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        camera pass, 3
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 5
        mode = 0 if pass == 10
        halt if pass >= 15
      end
    end

    game_player.run(prog)
  end

  # A scene that changes the kind of screen (one page or two), in a pass that puts the camera
  # back before the change and moves it again after: each pass still ends with the picture shown
  # from where the camera then is.
  def test_the_camera_put_back_before_a_change_of_screen_and_moved_after_it
    prog = program do
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
        fill_rect pass * 5, 40, 20, 20, :red
      end
      scene :field do
        screen :bitmap
        clear_screen :blue
        fill_rect pass * 5, 40, 20, 20, :red
      end
      game_loop do
        camera 0, 0
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        camera pass, 0 - pass
        mode = 1 if pass == 5
        mode = 0 if pass == 9
        halt if pass >= 14
      end
    end

    game_player.run(prog)
  end

  # A game that stops while a screen drawn from tiles is up shows it from where the camera is, as
  # the stopping pass left it: the background has moved since the pass before.
  def test_a_game_that_halts_on_tiles_shows_its_camera
    prog = program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      pass = var :pass, 0
      mode = var :mode, 0
      scene :title do
        screen :bitmap
        clear_screen :green
      end
      scene :field do
        screen :tiled
        land = background :field, tiles: :ground, map: ["#" * 32] * 20
        land.scroll_to pass, 0
        camera 12, 9
        halt if pass >= 6
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 3
      end
    end

    game_player.run(prog)
  end
end
