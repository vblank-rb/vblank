# frozen_string_literal: true

require "test_helper"

# Where a game stops, its camera is shown: a tear-free screen writes the camera with the next
# page, and a stopped game has no next page.
class TestGBAHaltedPicture < Minitest::Test
  include EmulatorSupport

  GBA = VBlank::IR::Backends::GBA
  Reference = VBlank::IR::Backends::Reference
  Verifier = VBlank::Diagnostics::Verifier
  PLACES = [[0, 0], [5, 7], [-4, 2], [9, -3], [-6, -8], [3, 4]].freeze

  def setup
    require_emulator!
  end

  def test_a_tear_free_screen_stops_where_the_camera_was_last
    places = PLACES
    assert_stops_as_the_interpreter_does(painting do
      at_x = table :at_x, places.map(&:first)
      at_y = table :at_y, places.map(&:last)
      pass = 0
      game_loop do
        call :paint_marks
        camera at_x[pass], at_y[pass]
        pass += 1
        halt if pass >= places.length
      end
    end)
  end

  # The page the pass before the stop painted is seen once as it was, and the camera moves it
  # from the frame after, as on the interpreter.
  def test_a_tear_free_screen_stopping_moves_its_camera_no_sooner_than_the_interpreter
    game = halting_game

    assert_equal pictures_of(Reference.new, game), pictures_of(GBA::CheckedRun.new, game)
  end

  # The last page stands unmoved for the one frame its pass gave it, and the frame after shows
  # it moved: a camera written a frame late leaves it standing for two.
  def test_a_tear_free_screen_stopping_moves_its_camera_no_later_than_the_interpreter
    game = halting_game
    unmoved = pictures_of(Reference.new, game).last
    moved = picture_at_stop(game)
    played = Verifier.new(game.build_rom(out: StringIO.new, err: StringIO.new), frames: 1)

    shown = Array.new(30) do
      played.step(1)
      every_pixel { |x, y| played.pixel_gba(x, y) }
    end

    refute_equal unmoved, moved
    assert_includes shown, unmoved
    assert_equal [unmoved, moved, moved], shown[shown.index(unmoved), 3]
  end

  # A game that halts on the pass that moves its camera, a pass to a place.
  private def halting_game
    places = PLACES
    painting do
      at_x = table :at_x, places.map(&:first)
      at_y = table :at_y, places.map(&:last)
      pass = 0
      game_loop do
        call :paint_marks
        camera at_x[pass], at_y[pass]
        pass += 1
        halt if pass >= places.length
      end
    end
  end

  # A halt in a timer's handler stops the game where no interrupt can arrive, so the camera must
  # not wait for one. The second pass moves the camera and is still busy when the tick halts.
  def test_a_halt_in_a_timers_tick_shows_the_camera
    assert_cartridge_stops_as_the_interpreter_does(painting do
      beat = timer :beat, per_second: 10
      beat.on_tick { halt }
      pass = 0
      busy = 0
      game_loop do
        call :paint_marks
        pass += 1
        if pass == 2
          camera 9, 5
          repeat(300_000) { busy += 1 }
        end
      end
    end)
  end

  # A push onto a full list stops the game by another way than `halt`.
  def test_a_push_onto_a_full_list_stops_where_the_camera_was_last
    assert_cartridge_stops_as_the_interpreter_does(painting do
      taken = list :taken, capacity: 4
      pass = 0
      game_loop do
        call :paint_marks
        pass += 1
        camera pass * 2, pass * 2
        taken.push pass
      end
    end)
  end

  private def painting(&body)
    VBlank.game("HALT", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      func(:paint_marks) do
        clear_screen :blue
        fill_rect 0, 0, 20, 12, :red
        fill_rect 100, 70, 40, 20, :green
      end
      instance_exec(&body)
    end
  end

  # Both builds of the game: the one made for checking and the one made to be played.
  private def assert_stops_as_the_interpreter_does(game)
    checked = GBA::CheckedRun.new
    checked.run(game.program(console: :gba), frames: 30)

    assert_equal picture_at_stop(game), every_pixel { |x, y| checked.screen.pixel(x, y) }, "the build made for checking"

    assert_cartridge_stops_as_the_interpreter_does(game)
  end

  # The build made to be played, alone: a game with a timer can not be checked, and a checked run
  # of a game that goes wrong raises with no picture to read.
  private def assert_cartridge_stops_as_the_interpreter_does(game)
    played = Verifier.new(game.build_rom(out: StringIO.new, err: StringIO.new), frames: 30)

    assert_equal picture_at_stop(game), every_pixel { |x, y| played.pixel_gba(x, y) }, "the build made to be played"
  end

  # A game that goes wrong stops with an error here, and its picture is still to be read.
  private def picture_at_stop(game)
    model = Reference.new
    begin
      model.run(game.program(console: :gba), frames: 30)
    rescue VBlank::IR::ProgramError
      nil
    end
    every_pixel { |x, y| model.screen.pixel(x, y) }
  end

  # The picture of each frame as +run+ plays +game+ to its stop.
  private def pictures_of(run, game)
    seen = []
    run.each_vblank { |_| seen << every_pixel { |x, y| run.screen.pixel(x, y) } }
    run.run(game.program(console: :gba), frames: 30)
    seen
  end

  private def every_pixel = (0...160).step(2).flat_map { |y| (0...240).step(2).map { |x| yield x, y } }
end
