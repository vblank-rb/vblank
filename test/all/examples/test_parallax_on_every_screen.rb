# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/parallax").to_s)

# examples/parallax.rb on each console it is written for: the sky, the trees and the ground stand
# where they do on an Advance's screen, counted from the bottom, whatever the screen's height.
class TestParallaxOnEveryScreen < Minitest::Test
  SKY   = VBlank::Graphics::Color.rgb(11, 17, 28)
  GRASS = VBlank::Graphics::Color.rgb(4, 18, 4)
  LEAF  = VBlank::Graphics::Color.rgb(2, 18, 4)

  def test_the_ground_stays_along_the_bottom_of_the_screen
    skip_unless_written_for Parallax::GAME
    screen = game_player.run(Parallax::GAME.program(console: game_console), frames: 4).screen
    bottom = screen.height

    assert_equal shown(SKY), screen.pixel(4, 4), "the far sky at the top"
    assert_equal shown(SKY), screen.pixel(8, bottom - 24), "the sky beside a tree's leaves"
    assert_equal shown(LEAF), screen.pixel(10, bottom - 22), "a tree on the grass"
    assert_equal shown(GRASS), screen.pixel(4, bottom - 12), "the grass line, second row from the bottom"
  end
end
