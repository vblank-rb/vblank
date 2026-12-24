# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# examples/piano.rb on each console it is written for: the keyboard runs the whole width of the
# screen at its foot, and the two hands stand over its middle as they do on an Advance's screen.
# What each cartridge sounds is in test/lowering/<console>/examples/.
class TestPianoOnEveryScreen < Minitest::Test
  HANDS_FROM = 90 # the first row of the hands, on the Advance's screen

  private def program
    skip_unless_written_for Piano::GAME
    Piano::GAME.program(console: game_console)
  end

  def test_the_keyboard_runs_the_whole_width_at_the_foot_of_the_screen
    screen = game_player.run(program, frames: 4).screen
    row = screen.height - 10

    (0...screen.width).step(Piano::KEY_W) do |x|
      assert_equal shown(:black), screen.pixel(x, row), "the line at the left of the key at #{x}"
      assert_equal shown(:white), screen.pixel(x + 8, row), "the key at #{x}"
    end
  end

  # The Advance's picture, from the hands down, is found whole on every screen: moved down to its
  # foot, and right by whole keys to the middle of it.
  def test_the_hands_stand_over_the_same_keys_as_on_the_advance
    here = game_player.run(program, frames: 16).screen
    advance = Reference.new.run(Piano::GAME.program(console: :gba), frames: 16).screen
    left = (here.width - advance.width) / 2 / Piano::KEY_W * Piano::KEY_W
    down = here.height - advance.height

    differs = (HANDS_FROM...advance.height).to_a.product((0...advance.width).to_a).reject do |y, x|
      here.pixel(x + left, y + down) == shown(advance.pixel(x, y))
    end
    assert_empty differs.first(5), "#{differs.size} pixels differ, rows and columns of the Advance's screen"
  end
end
