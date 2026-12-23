# frozen_string_literal: true

require "test_helper"

# A camera moved far past a painted picture, a screen or more and past what 16 bits hold, on the
# PlayStation: the screen is all black, or the sliver of the picture still in the window, and the
# picture is whole once the camera is back. The Genesis holds its camera to a few screens, so these
# places are asked here.
class TestCameraFarOffOnThePlayStation < Minitest::Test
  PLACES = [[319, 0], [320, 0], [-319, 0], [-320, 0], [0, 239], [0, 240], [0, -239], [0, -240], [1000, 3],
            [-70_000, 70_000], [2_147_483_647, -2_147_483_648], [1, 1]].freeze

  private def far_game(passes:, tear_free:)
    places = PLACES
    VBlank.game("FAROFF", consoles: [game_console]) do
      screen :bitmap, tear_free: tear_free
      at_x = table :at_x, places.map(&:first), width: :word
      at_y = table :at_y, places.map(&:last), width: :word
      pass = var :pass, 0
      game_loop do
        clear_screen :blue
        fill_rect 0, 0, 1, screen_height, :red
        fill_rect screen_width - 1, 0, 1, screen_height, :green
        fill_rect 0, screen_height - 1, screen_width, 1, :white
        camera at_x[pass], at_y[pass]
        pass += 1
        halt if pass >= passes
      end
    end.program(console: game_console)
  end

  def test_the_last_sliver_of_the_picture_shows
    i = game_player.run(far_game(passes: 1, tear_free: false))

    assert_equal VBlank::Testing.shown(:green), i.screen.pixel(0, 0), "the camera a column short of the whole width"
    assert_equal VBlank::Testing.shown(:black), i.screen.pixel(1, 0)
  end

  def test_every_place_far_off_on_one_page_and_two
    [false, true].each do |tear_free|
      i = game_player.run(far_game(passes: PLACES.length, tear_free: tear_free))

      assert_equal VBlank::Testing.shown(:blue), i.screen.pixel(5, 5), "back at (1, 1), tear_free: #{tear_free}"
    end
  end
  # A place is drawn by the graphics chip with its drawing area and texture window set for its
  # faces, which the black past the picture's edges must not be held to.
  def test_the_camera_moves_a_place_drawn_every_pass
    prog = VBlank.game("FARPLACE", consoles: [game_console]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: Array.new(64) { |at| at.even? ? 0x001F : 0x03E0 }
      place :wall do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      pass = var :pass, 0
      game_loop do
        clear_screen :blue
        draw_place :wall, seen_by: eye
        camera pass * 37 - 80, 40 - pass * 23
        pass += 1
        halt if pass >= 6
      end
    end.program(console: game_console)

    game_player.run(prog)
  end

  # A handler that waits ends a frame of its own, shown with the camera where it is then: asked
  # here, where the screen keeps two pages and the camera copies the one shown.
  def test_a_handler_that_waits_is_shown_with_the_camera
    prog = VBlank.game("WAITCAM", consoles: [game_console]) do
      screen :bitmap, tear_free: true
      at = var :at, 0
      beat = timer :beat, per_second: 10
      beat.on_tick do
        fill_rect at * 8, 50, 6, 6, :green
        at += 1
        camera at, at
        wait_vblank
      end
      pass = var :pass, 0
      game_loop do
        clear_screen :blue
        pass += 1
        halt if pass >= 30
      end
    end.program(console: game_console)

    game_player.run(prog)
  end
end
