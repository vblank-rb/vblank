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

  # A game that paints its title and draws its field from tiles. The title leaves the camera at
  # (3, 5), and the field, four passes in, moves it to (12, 9), over a scroll of its own.
  private def field_after_title_game(passes:, loads_first: false)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        camera 3, 5
      end
      scene :field, loads_first: loads_first do
        screen :tiled
        land = background :field, tiles: :ground, map: ["#" * 32] * 20
        land.scroll_to 2, 0
        sprite :hero, at: [80, 60]
        camera 12, 9 if pass >= 4
        halt if pass >= passes
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
      end
    end
  end

  # A game that paints its title and shakes its field, which is drawn from tiles, at its fourth
  # pass, for +frames+ frames.
  private def shaken_field_game(frames: 3, passes: 12)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        sprite :hero, at: [80, 60]
        shake_screen intensity: 3, frames: frames if pass == 4
        halt if pass >= passes
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
      end
    end
  end

  # A game whose title paints a red square and whose field, drawn from tiles, moves the camera. The
  # field is up from the second pass to the fifth, so the title comes back to a camera moved while
  # the tiles were up. With no +screen_line+ the title paints on the screen the game starts on.
  private def title_again_game(screen_line: true)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap if screen_line
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        camera 8, 4
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 5
        halt if pass >= 8
      end
    end
  end

  # A game that starts on its field of tiles, with the camera moved as it starts, and goes to its
  # painted title at its third pass.
  private def tiles_first_game(passes:)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 1
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        sprite :hero, at: [80, 60]
      end
      camera 5, 3
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 0 if pass == 3
        halt if pass >= passes
      end
    end
  end

  # A game whose title has no screen line and paints once, on the screen the game starts on, with a
  # field of tiles that shows a sprite and has not come up yet. The camera is at (5, 3).
  private def painted_once_game
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        if pass == 0
          clear_screen :green
          fill_rect 40, 40, 20, 20, :red
        end
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        sprite :hero, at: [80, 60]
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        camera 5, 3
        pass += 1
        halt if pass >= 4
      end
    end
  end

  # A game whose title is empty and names no screen, beside a field drawn from tiles, with the
  # camera moved across a pixel more each pass. Nothing is painted, so its screens are all tiled.
  private def empty_title_game
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        sprite :hero, at: [80, 60]
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        camera pass, 3
        pass += 1
        mode = 1 if pass == 2
        halt if pass >= 5
      end
    end
  end

  # A game that moves no camera, whose painted title comes back after a field that scrolls a
  # background of its own.
  private def scrolled_field_game
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :tiled
        land = background :field, tiles: :ground, map: ["#" * 32] * 20
        land.scroll_to 5, 3
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 5
        halt if pass >= 8
      end
    end
  end

  # A game whose first screen line, in its setting up, is a tiled one. Its title is painted and its
  # field moves the camera, up from the second pass to the fifth.
  private def tiled_setup_game(passes:)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      screen :tiled
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        camera 12, 4
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 5
        halt if pass >= passes
      end
    end
  end

  # A game whose painted title loads first, after a field that moved the camera. The loop paints a
  # red square on the pass the title takes the screen, when the title's own work has not run yet,
  # and the game stops on that pass.
  private def painted_loads_first_game
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = var :mode, 1
      pass = var :pass, 0
      scene :title, loads_first: true do
        screen :bitmap
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
        camera 8, 4
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        if mode == 0
          fill_rect 40, 40, 20, 20, :red
          halt
        end
        mode = 0 if pass == 3
      end
    end
  end

  # A background declared outside every scene and scrolled every pass, beside a painted title that
  # moves no camera. The field comes up at the fourth pass, and the title comes back at the
  # seventh.
  private def shared_scroll_game(passes:)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      screen :tiled
      land = background :land, tiles: :ground, map: ["#" * 32] * 20
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :tiled
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        land.scroll_to 5, 3
        mode = 1 if pass == 4
        mode = 0 if pass == 7
        halt if pass >= passes
      end
    end
  end

  # A sprite every screen shows, on a tiled screen and then, from the third pass, on a turning one,
  # with the camera moved within
  # the turning picture, so none of it shows past an edge.
  private def turning_screen_game(passes:)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      screen :tiled
      sprite :hero, at: [80, 60]
      mode = var :mode, 0
      pass = var :pass, 0
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
      end
      scene :turn do
        screen :rotozoom
        background :turn, tiles: :ground, map: ["#" * 32] * 32
      end
      game_loop do
        case mode
        when 0 then call :field
        when 1 then call :turn
        end
        camera 12, 8
        pass += 1
        mode = 1 if pass == 3
        halt if pass >= passes
      end
    end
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

  # In a game with both kinds of screen the camera over tiles is what it is in a game of tiles
  # alone: added to the background's own scroll, the sprites moved the other way, and past the
  # screen's edge the map carries on.
  def test_the_camera_over_tiles_adds_to_the_scroll_and_moves_the_sprites
    i = game_player.run(field_after_title_game(passes: 7))

    assert_equal BLUE, i.screen.pixel(0, 100), "14 pixels into the stripes: the scroll of 2 and the camera's 12"
    assert_equal RED, i.screen.pixel(2, 100)
    assert_equal RED, i.screen.pixel(i.screen.width - 6, 100), "past the screen's own width the map carries on"
    assert_equal GREEN, i.screen.pixel(68, 51), "the sprite moved the other way"
    assert_equal RED, i.screen.pixel(76, 51), "eight across from it, clear of it"
  end

  def test_a_camera_left_where_a_painted_screen_put_it_moves_the_tiles_after
    i = game_player.run(field_after_title_game(passes: 3))

    assert_equal BLUE, i.screen.pixel(0, 100), "5 pixels in: the scroll of 2 and the title's 3"
    assert_equal RED, i.screen.pixel(3, 100)
    assert_equal GREEN, i.screen.pixel(77, 55)
  end

  # The sprites are placed at the wait before the tiled screen comes up, while the painted one is
  # still up, so they are at the camera's place from the first frame of tiles.
  def test_a_sprite_is_at_the_cameras_place_on_the_first_tiled_pass_after_a_painted_screen
    i = game_player.run(field_after_title_game(passes: 2))

    assert_equal GREEN, i.screen.pixel(77, 55), "the sprite at (80, 60), from a camera at (3, 5)"
    assert_equal GREEN, i.screen.pixel(84, 62)
    refute_equal GREEN, i.screen.pixel(85, 63)
  end

  def test_a_scene_that_loads_first_takes_the_camera_from_a_painted_screen
    i = game_player.run(field_after_title_game(passes: 5, loads_first: true))

    assert_equal BLUE, i.screen.pixel(0, 100), "14 pixels into the stripes"
    assert_equal RED, i.screen.pixel(2, 100)
    assert_equal GREEN, i.screen.pixel(68, 51)
  end

  def test_a_shake_of_tiles_beside_a_painted_screen_puts_them_back
    i = game_player.run(shaken_field_game)

    assert_equal RED, i.screen.pixel(0, 100)
    assert_equal BLUE, i.screen.pixel(4, 100)
  end

  def test_a_painted_screen_shows_the_camera_moved_while_tiles_were_up
    i = game_player.run(title_again_game)

    assert_equal GREEN, i.screen.pixel(31, 36)
    assert_equal RED, i.screen.pixel(32, 36), "the square at (40, 40), from a camera at (8, 4)"
    assert_equal RED, i.screen.pixel(51, 55)
    assert_equal GREEN, i.screen.pixel(52, 55)
  end

  def test_a_painted_scene_with_no_screen_line_keeps_the_camera
    i = game_player.run(title_again_game(screen_line: false))

    assert_equal GREEN, i.screen.pixel(31, 36)
    assert_equal RED, i.screen.pixel(32, 36)
    assert_equal GREEN, i.screen.pixel(52, 55)
  end

  def test_a_title_with_no_screen_line_painted_once_stays_as_the_camera_moves
    i = game_player.run(painted_once_game)

    assert_equal RED, i.screen.pixel(35, 37), "the square at (40, 40), from a camera at (5, 3)"
    assert_equal GREEN, i.screen.pixel(34, 37)
  end

  # The camera shown is the halting pass's, 4, or the pass's before it where the console places the
  # sprites and the scroll after a wait.
  def test_an_empty_scene_with_no_screen_line_is_not_a_painted_one
    i = game_player.run(empty_title_game)
    camera = 4 - framework_drawing_lag

    assert_equal GREEN, i.screen.pixel(80 - camera, 57), "the sprite at (80, 60), from the camera"
    assert_equal GREEN, i.screen.pixel(87 - camera, 57)
    refute_equal GREEN, i.screen.pixel(88 - camera, 57)
    assert_equal BLUE, i.screen.pixel(7 - camera, 100), "the last blue of the first stripes"
    assert_equal RED, i.screen.pixel(8 - camera, 100)
  end

  def test_a_painted_screen_is_at_its_corner_again_after_a_field_that_scrolls
    i = game_player.run(scrolled_field_game)

    assert_equal GREEN, i.screen.pixel(39, 40)
    assert_equal RED, i.screen.pixel(40, 40)
    assert_equal GREEN, i.screen.pixel(60, 40)
  end

  # One pass in the middle of a shake: the camera is at (-3, -3), so what is at (0, 0) of the
  # picture shows at (3, 3), and the map's far end shows left of it.
  def test_a_shake_of_tiles_moves_them_while_it_runs
    i = game_player.run(shaken_field_game(frames: 20, passes: 5))

    assert_equal BLUE, i.screen.pixel(0, 100)
    assert_equal RED, i.screen.pixel(3, 100)
    assert_equal BLUE, i.screen.pixel(7, 100)
    assert_equal GREEN, i.screen.pixel(90, 63), "the sprite moved with the tiles"
    refute_equal GREEN, i.screen.pixel(82, 63)
  end

  def test_a_game_that_starts_on_tiles_shows_its_camera
    i = game_player.run(tiles_first_game(passes: 2))

    assert_equal BLUE, i.screen.pixel(0, 100), "five pixels into the stripes"
    assert_equal RED, i.screen.pixel(3, 100)
    assert_equal GREEN, i.screen.pixel(75, 57)
  end

  def test_the_camera_of_a_game_that_starts_on_tiles_moves_its_painted_title
    i = game_player.run(tiles_first_game(passes: 5))

    assert_equal GREEN, i.screen.pixel(34, 37)
    assert_equal RED, i.screen.pixel(35, 37), "the square at (40, 40), from a camera at (5, 3)"
    assert_equal GREEN, i.screen.pixel(55, 37)
  end

  def test_a_game_that_sets_up_a_tiled_screen_moves_both_kinds_with_the_camera
    tiles = game_player.run(tiled_setup_game(passes: 4))
    assert_equal BLUE, tiles.screen.pixel(0, 100), "twelve pixels into the stripes"
    assert_equal RED, tiles.screen.pixel(4, 100)

    painted = game_player.run(tiled_setup_game(passes: 8))
    assert_equal GREEN, painted.screen.pixel(27, 36)
    assert_equal RED, painted.screen.pixel(28, 36), "the square at (40, 40), from a camera at (12, 4)"
  end

  def test_a_painted_scene_that_loads_first_has_the_camera_on_the_pass_it_takes_the_screen
    i = game_player.run(painted_loads_first_game)

    assert_equal BLACK, i.screen.pixel(31, 36)
    assert_equal RED, i.screen.pixel(32, 36)
    assert_equal BLACK, i.screen.pixel(52, 55)
  end

  def test_a_background_scrolled_outside_every_scene_leaves_a_painted_screen_still
    i = game_player.run(shared_scroll_game(passes: 3))

    assert_equal GREEN, i.screen.pixel(39, 40)
    assert_equal RED, i.screen.pixel(40, 40)
    assert_equal GREEN, i.screen.pixel(40, 39)
  end

  def test_a_painted_screen_that_comes_back_after_a_scrolled_one_is_still
    i = game_player.run(shared_scroll_game(passes: 9))

    assert_equal GREEN, i.screen.pixel(39, 40)
    assert_equal RED, i.screen.pixel(40, 40)
    assert_equal GREEN, i.screen.pixel(40, 39)
  end

  def test_a_background_scrolled_outside_every_scene_is_scrolled_once_its_screen_is_back
    i = game_player.run(shared_scroll_game(passes: 6))

    assert_equal BLUE, i.screen.pixel(0, 100), "five pixels into the stripes"
    assert_equal RED, i.screen.pixel(3, 100)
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
