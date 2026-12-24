# frozen_string_literal: true

require "test_helper"

# The way the refusals of an angle give (test_fraction_steps.rb): the game keeps the angle, and
# gives `angle=` its `.to_i`.
class TestFractionStepsOnTheAdvance < Minitest::Test
  def test_an_angle_the_game_keeps_turns_by_fractions
    player = game_player.run(kept_angle_game.program(console: game_console), frames: 9)
    passes = player[:passes]

    assert_operator passes, :>, 4
    assert_equal passes / 2, player[:turned_whole]
  end

  private def kept_angle_game
    VBlank.game("ANGLE KEPT", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      ship = sprite :dot, at: [4, 4]
      heading = 0
      passes = 0
      turned_whole = 0
      game_loop do
        passes += 1
        heading += 0.5
        ship.angle = heading.to_i
        turned_whole = ship.angle
      end
    end
  end
end
