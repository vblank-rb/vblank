# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/sparks").to_s)

# examples/sparks.rb on whichever console the run plays: a taller screen has further to fall, so its
# sparks fall faster and the shower is not left in the top of it.
class TestSparksOnEveryScreen < Minitest::Test
  def test_the_shower_reaches_past_the_middle_of_the_screen
    screen = game_player.run(Sparks::GAME.program(console: game_console), frames: Sparks::SLOTS * 3).screen
    yellow = VBlank::Graphics::Color.resolve(:yellow)
    lowest = (0...screen.height).reverse_each.find { |y| (0...screen.width).any? { |x| screen.pixel(x, y) == yellow } }

    assert_operator lowest, :>, screen.height / 2, "the lowest spark on a screen of #{screen.height} rows"
  end
end
