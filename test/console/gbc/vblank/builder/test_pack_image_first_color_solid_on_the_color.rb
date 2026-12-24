# frozen_string_literal: true

require "shares_pack_colors_game"
require "pack_first_color_solid_tests"

# A field from the data pack and a bar of pictures of its tiles, both told `first_color_solid:
# true`: a place 0 of a bank's list is a colour on each, and the two show it alike at every step.
# The run holds the cartridge to the interpreter every pass.
class TestPackImageFirstColorSolidOnTheColor < Minitest::Test
  include SharesPackColorsGame

  # Every bank starts with a colour that is not black, the backdrop.
  SCREEN = PackFirstColorSolidGames::SOLID_SCREEN

  def test_the_bar_shows_the_fields_colors_with_place_zero_a_colour
    Dir.mktmpdir { |folder| assert_bar_shows_fields_colors(shares_pack_program(color_original(folder, SCREEN), solid: true)) }
  end

  def test_the_bar_shows_the_fields_colors_while_a_tile_of_the_field_takes_turns
    Dir.mktmpdir do |folder|
      assert_bar_shows_fields_colors(shares_pack_program(color_original(folder, SCREEN), solid: true, turning: true))
    end
  end

  private def assert_bar_shows_fields_colors(program)
    (2..COLOR_WALK_STEPS + 3).each do |frames|
      screen = game_player.run(program, frames: frames).screen
      field = Array.new(8) { |y| Array.new(8) { |x| screen.pixel(x, y) } }
      bar = Array.new(8) { |y| Array.new(8) { |x| screen.pixel(x, BAR_TOP + y) } }

      assert_equal field, bar, "after #{frames} frames"
      refute_includes bar.flatten, 0, "after #{frames} frames, no pixel of the bar is the backdrop"
    end
  end
end
