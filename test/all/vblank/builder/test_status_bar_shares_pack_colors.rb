# frozen_string_literal: true

require "test_helper"
require "pack_background_tests"
require "shares_pack_colors_game"

# A field from the data pack whose every bank of colours walks by one number, and a status bar of
# pictures of the pack's tiles in the first bank's list, sharing the field's colours.
class TestStatusBarSharesPackColors < Minitest::Test
  include SharesPackColorsGame

  # The bar's cells show tile 1 and tile 2 as the field's first cells do, pixel for pixel, at
  # every step of the walk and after it.
  def test_the_bar_shows_the_fields_colors_at_every_step
    Dir.mktmpdir do |folder|
      program = shares_pack_program(color_original(folder))
      seen = (2..COLOR_WALK_STEPS + 3).map do |frames|
        screen = game_player.run(program, frames: frames).screen
        field = Array.new(8) { |y| Array.new(8) { |x| screen.pixel(x, y) } }
        bar = Array.new(8) { |y| Array.new(8) { |x| screen.pixel(x, BAR_TOP + y) } }
        assert_equal field, bar, "after #{frames} frames"
        bar
      end
      assert_operator seen.uniq.length, :>, 2, "the walk changed what the bar shows"
    end
  end
end
