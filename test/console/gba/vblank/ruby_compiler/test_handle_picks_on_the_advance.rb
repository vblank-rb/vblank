# frozen_string_literal: true

require "test_helper"

# One of a sprite and a background, picked as the game plays from an Array written out in the
# line: `[hero, world][k].angle`. Both turn on the Advance, so the line turns the one picked, as
# the same game does with a `case` that writes each out.
class TestHandlePicksOnTheAdvance < Minitest::Test
  private def angles_of(&turning)
    game = VBlank.game("ONE OF TWO TURNS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "a" => :dot
      world = background :world, tiles: :set, map: ["a" * 32] * 32
      hero = sprite :dot, at: [40, 40]
      k = 0
      passes = 0
      hero_angle = 0
      world_angle = 0
      game_loop do
        passes += 1
        k = 1 if passes > 2
        instance_exec(hero, world, k, &turning)
        hero_angle = hero.angle
        world_angle = world.angle
      end
    end
    player = game_player.run(game.program(console: :gba), frames: 5)
    [player[:hero_angle], player[:world_angle]]
  end

  def test_the_one_picked_from_an_array_written_in_the_line_turns
    written = angles_of do |hero, world, k|
      case k
      when 0 then hero.angle += 3
      else world.angle += 3
      end
    end

    refute_includes written, 0, "the written game turns each of the two"
    assert_equal written, angles_of { |hero, world, k| [hero, world][k].angle += 3 }
  end
end
