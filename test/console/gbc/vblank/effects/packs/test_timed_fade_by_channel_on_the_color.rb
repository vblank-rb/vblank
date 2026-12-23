# frozen_string_literal: true

require "test_helper"
require "timed_fade_by_channel_tests"

# The tests of TimedFadeByChannelTests on the Game Boy Color, and the one with a background whose
# pictures show their first colour, which only the Color has.
class TestTimedFadeByChannelOnTheColor < Minitest::Test
  include TimedFadeByChannelTests

  private def console = :gbc

  def test_colours_changed_while_the_screen_is_white_come_back_as_the_new_ones
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      colors :day, [rgb(0, 17, 29), rgb(31, 9, 3)]
      colors :night, [rgb(3, 4, 12), rgb(20, 0, 8)]
      image :split, width: 8, height: 8, colors: :day, places: Array.new(64) { |i| (i % 8) / 4 },
                    first_color_solid: true
      tiles :ground, "#" => :split
      field = background :field, tiles: :ground, map: ["#" * 32] * 32
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_out :white, frames: 8, by_channel: true if pass == 2
        field.draw_with %i[day night], showing: (pass / 20).clamp(0, 1)
        fade_in if pass == 30
      end
    end
    builder.finalize_program
    screen = game_player.run(builder.program, frames: 60).screen

    assert_equal 3 | (4 << 5) | (12 << 10), screen.pixel(1, 1)
    assert_equal 20 | (8 << 10), screen.pixel(5, 1)
  end
end
