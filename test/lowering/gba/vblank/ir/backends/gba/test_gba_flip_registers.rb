# frozen_string_literal: true

require "test_helper"

# A tear-free screen shows the picture a pass drew at the page flip after it, and what the pass
# did to the whole picture with it: a fade, a fade held to a rectangle, pixelation. Each is read
# off every frame of the cartridge and held to the interpreter's, since an effect that comes a
# frame early looks right once it holds still.
class TestGBAFlipRegisters < Minitest::Test
  FRAMES = 12

  CENTER = [120, 80].freeze

  private def frames_of(game, points)
    require_emulator!
    program = game.program(console: :gba)
    [VBlank::IR::Backends::Reference.new, VBlank::IR::Backends::GBA::HeadlessRun.new].map do |run|
      seen = []
      run.each_vblank { |_| seen << points.map { |x, y| run.screen.pixel(x, y) } }
      run.run(program, frames: FRAMES)
      seen
    end
  end

  private def assert_shows_as_interpreter(game, points = [CENTER])
    model, console = frames_of(game, points)

    assert_operator model.uniq.size, :>, 1, "the game shows nothing that changes"
    # The screen is held off, white, until the first wait ends, so frame 1 is left out.
    assert_equal model.drop(1), console.drop(1)
  end

  def test_a_fade_comes_with_the_picture_of_its_pass
    assert_shows_as_interpreter(VBlank.game("FLIPFADE", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      level = 0
      game_loop do
        clear_screen :white
        level += 20 if level < 100
        fade :black, level
      end
    end)
  end

  def test_a_tint_that_takes_over_from_a_fade_shows_no_picture_with_neither
    assert_shows_as_interpreter(VBlank.game("FADETINT", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      pass = 0
      game_loop do
        clear_screen :white
        pass += 1
        fade :black, 100 if pass == 3
        tint :red, 40 if pass == 6
      end
    end)
  end

  def test_a_fade_that_takes_over_from_a_tint_shows_no_picture_with_both
    assert_shows_as_interpreter(VBlank.game("TINTFADE", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      pass = 0
      game_loop do
        clear_screen :white
        pass += 1
        tint :red, 60 if pass == 3
        fade :black, 40 if pass == 6
      end
    end)
  end

  def test_a_fade_held_to_a_rectangle_comes_with_its_picture
    game = VBlank.game("FLIPWINDOW", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      pass = 0
      game_loop do
        clear_screen :white
        pass += 1
        fade :black, 50, inside: [20, 20, 40, 40] if pass == 3
        fade :black, 75, outside: [100, 60, 40, 40] if pass == 6
      end
    end

    assert_shows_as_interpreter(game, [CENTER, [30, 30], [200, 140]])
  end

  # A white dot at a corner of a block fills the block.
  def test_pixelation_comes_with_its_picture
    game = VBlank.game("FLIPBLOCKS", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      pass = 0
      game_loop do
        clear_screen :black
        pixel 120, 80, :white
        pass += 1
        pixelate 8 if pass == 3
        pixelate 1 if pass == 7
      end
    end

    assert_shows_as_interpreter(game, [[123, 83]])
  end

  # The loop sets the camera for whichever screen is up, so whether it waits for the flip is
  # asked as the game runs.
  def test_a_camera_set_between_scenes_comes_with_the_picture_of_its_pass
    game = VBlank.game("FLIPCAMERA", consoles: [:gba]) do
      mode = 0
      pass = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
        fill_rect 40, 40, 20, 20, :red
      end
      scene :field do
        screen :bitmap
        clear_screen :blue
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        camera pass, 0
        mode = 1 if pass == 100
      end
    end

    assert_shows_as_interpreter(game, [[30, 50], [33, 50], [36, 50], [39, 50], [50, 50]])
  end

  # A painted screen has no flip, so the camera kept for the one that will not come is written as
  # it takes over. The frame of the change is left out: it drops the last tear-free page.
  def test_a_camera_set_as_a_painted_screen_takes_over_is_shown
    game = VBlank.game("CAMENTER", consoles: [:gba]) do
      mode = 0
      pass = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :bitmap
        clear_screen :white
        fill_rect 40, 40, 60, 60, :red
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        camera 30, 0 if pass == 4
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end
    model, console = frames_of(game, [[15, 50], [45, 50], [80, 50]])

    assert_equal model.drop(5), console.drop(5)
  end

  # ...and one moved while it is up goes to the display at once.
  def test_a_camera_moved_on_a_painted_screen_moves_it
    game = VBlank.game("CAMPAINT", consoles: [:gba]) do
      mode = 0
      pass = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :bitmap
        clear_screen :white
        fill_rect 40, 40, 60, 60, :red
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 3
        camera pass * 4, 0
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end
    model, console = frames_of(game, [[15, 50], [45, 50], [80, 50]])

    assert_operator model.drop(5).uniq.size, :>, 1, "the camera moves nothing"
    assert_equal model.drop(5), console.drop(5)
  end

  # No page flip follows a game that stops, so what was waiting for one is written as it stops.
  def test_a_fade_on_the_pass_a_game_stops_on_is_shown
    game = VBlank.game("FADEHALT", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      pass = 0
      game_loop do
        clear_screen :white
        pass += 1
        fade :black, 50 if pass == 4
        halt if pass == 4
      end
    end

    require_emulator!
    program = game.program(console: :gba)
    model, console = [VBlank::IR::Backends::Reference.new, VBlank::IR::Backends::GBA::HeadlessRun.new].map do |run|
      run.run(program, frames: FRAMES)
      run.screen.pixel(*CENTER)
    end

    assert_equal model, console, "what the screen shows once the game has stopped"
  end

  # The tint is in the colors and the fade is the display's, so the fade has to take the tint
  # out of them. With a second kind of screen in the game, which screen is up is asked first.
  def test_a_fade_takes_a_tint_off_in_a_game_with_a_second_screen
    assert_shows_as_interpreter(VBlank.game("TWOTINT", consoles: [:gba]) do
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :bitmap
        clear_screen :white
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 100
        tint :red, 50 if pass == 4
        fade :black, 50 if pass == 6
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end)
  end
end
