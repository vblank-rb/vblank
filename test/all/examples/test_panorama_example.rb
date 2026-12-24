# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/panorama").to_s)

# The picture wider than the Advance's screen (examples/panorama.rb): shown whole where the screen
# fits it, and panned across where it does not, on an Advance and a Super Nintendo. The choice is
# made by reading the screen's size while the game is built. A Super Nintendo and a Genesis lay the
# picture out from tiles (examples/panorama/tiled.rb), and the others paint it (painted.rb).
class TestPanoramaExample < Minitest::Test
  # Whether this run's player can play the tree a computer's build plays: a computer's own build,
  # or the interpreter, which is the answer key for every build. A cartridge plays its console's.
  private def plays_computer_builds? = computer_run? || !VBlank::Testing.checked?

  private def console_program
    skip_unless_written_for Panorama::GAME
    Panorama.program(console: game_console)
  end

  private def middle_row(program) = program.described_console.screen_height / 2

  # The width of the screen each console has.
  CONSOLE_WIDTHS = { gba: 240, snes: 256, genesis: 320, ps1: 320, dos: 320 }.freeze

  def test_a_computer_shows_the_whole_picture
    skip_unless_written_for Panorama::GAME
    program = Panorama.program(console: game_console, for_computer: plays_computer_builds?)
    width = program.described_console.screen_width
    screen = game_player.run(program, frames: 3).screen
    row = middle_row(program)

    if plays_computer_builds?
      assert_equal 320, width
      assert_equal shown(:red), screen.pixel(0, row), "the left post"
      assert_equal shown(:blue), screen.pixel(319, row), "the right post"
    else
      assert_equal CONSOLE_WIDTHS.fetch(game_console), width, "a cartridge keeps its console's screen"
    end
  end

  # The picture stands in the middle of the screen's height and, where it fits, of its width: the
  # sun, the sky and the ground are where the picture has them, and nothing shows above or below it.
  def test_the_picture_stands_in_the_middle_of_the_screen
    program = console_program
    console = program.described_console
    screen = game_player.run(program, frames: 3).screen
    left = [(console.screen_width - Panorama::WIDTH) / 2, 0].max
    top = (console.screen_height - Panorama::HEIGHT) / 2
    # A screen too narrow for the picture has panned a pixel or two by now, far less than the sun is
    # wide, so the column of the sun's middle still crosses it.
    column = left + Panorama::SUN_X

    assert_equal shown(:cyan), screen.pixel(column, top + 30), "the sky"
    assert_equal shown(:yellow), screen.pixel(column, top + Panorama::SUN_Y), "the sun"
    assert_equal shown(:green), screen.pixel(column, top + Panorama::HORIZON + 10), "the ground"
    return unless top.positive?

    assert_equal shown(:black), screen.pixel(column, top - 1), "above the picture"
    assert_equal shown(:cyan), screen.pixel(column, top), "the picture's first row"
    assert_equal shown(:green), screen.pixel(column, top + Panorama::HEIGHT - 1), "its last row"
    assert_equal shown(:black), screen.pixel(column, top + Panorama::HEIGHT), "below the picture"
  end

  # Start goes to the walk, a scene laid out for 240×160: a computer shows that size in the middle of
  # its 320×200 window, a console its own screen, and the walker stands at (120, 80) on it.
  def test_the_walk_has_a_screen_of_its_own
    skip_unless_written_for Panorama::GAME
    program = Panorama.program(console: game_console, for_computer: plays_computer_builds?)
    player = game_player
    player.input_each_frame { |frame| frame == 3 ? [:start] : [] }
    played = player.run(program, frames: 8)
    width, height = played.shown_screen_size
    middle_x, middle_y = Panorama::WALK.map { |side| side / 2 }

    expected = plays_computer_builds? ? Panorama::WALK : program.described_console.screen_size
    assert_equal expected, [width, height]
    assert_equal shown(:white), played.screen.pixel(middle_x + 1, middle_y + 1), "the walker"
    assert_equal shown(:gray), played.screen.pixel(0, 0), "the walk's ground"
  end

  # The walker moves with the D-pad and leaves no trail, and B goes back to the picture.
  def test_the_walker_moves_and_b_goes_back_to_the_picture
    program = console_program
    console = program.described_console
    player = game_player
    player.input_each_frame do |frame|
      case frame
      when 3 then [:start]
      when 6..15 then [:right]
      when 24 then [:b]
      else []
      end
    end
    walked = nil
    player.each_vblank { |frame| walked ||= [player.screen.pixel(121, 81), player.screen.pixel(141, 81)] if frame == 20 }
    player.run(program, frames: 30)

    assert_equal [shown(:gray), shown(:white)], walked, "where the walker was, and where it is"
    top = (console.screen_height - Panorama::HEIGHT) / 2
    left = [(console.screen_width - Panorama::WIDTH) / 2, 0].max
    assert_equal shown(:yellow), player.screen.pixel(left + Panorama::SUN_X, top + Panorama::SUN_Y), "the sun again"
  end

  # The console's screen starts at the left edge of the picture and pans until its right edge shows.
  # A screen as wide as the picture shows both edges from the start.
  def test_a_console_shows_both_edges_of_the_picture
    program = console_program
    width = program.described_console.screen_width
    row = middle_row(program)
    player = game_player
    left_seen = right_seen = false
    player.each_vblank do
      left_seen ||= player.screen.pixel(0, row) == shown(:red)
      right_seen ||= player.screen.pixel(width - 1, row) == shown(:blue)
    end
    player.run(program, frames: Panorama::WIDTH - width + 4)

    assert left_seen, "the left post shows at the start"
    assert right_seen, "the right post shows once the screen has panned"
  end
end
