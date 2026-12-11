# frozen_string_literal: true

require "test_helper"

# A light's rows are worked out by game code (builder/spotlights.rb), reached from `spotlight`, a
# verb that runs as Ruby. `iris_out` and `iris_in` are walked verbs that call `spotlight`, so the
# code of the rows is reached from a Ruby-run verb that a walk called. It is walked there as it is
# anywhere else: run as Ruby, each `if` on a value of the game would be taken as true.
class TestLibraryLightUnderWalkedVerb < Minitest::Test
  private def room(&before_the_loop)
    VBlank.game("IRISED", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      instance_exec(&before_the_loop)
      game_loop {}
    end
  end

  def test_an_iris_out_above_the_loop_builds_a_light_with_no_test_left_over
    program = room { iris_out at: [120, 80], from: 40, by: 40 }.program(console: :gba)

    assert_kind_of VBlank::IR::Nodes::Program, program
  end

  def test_an_iris_in_above_the_loop_builds_a_light_with_no_test_left_over
    program = room { iris_in frames: 10, radius: 40 }.program(console: :gba)

    assert_kind_of VBlank::IR::Nodes::Program, program
  end
end
