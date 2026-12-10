# frozen_string_literal: true

require "test_helper"

# A clamp whose ends the game works out can stop the game, as Ruby's does when the low end is above
# the high end. The build warns of that stop in the game's own code. Where the clamp is in a file of
# VBlank's own library that the compiler walks, the game's author cannot change the line, so the
# build does not warn of it.
class TestLibraryWalkClamp < Minitest::Test
  private def warnings_of(&game)
    err = StringIO.new
    VBlank.build("CLAMPS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_clamp_with_played_ends_in_the_game_is_warned_of
    words = warnings_of do
      screen :bitmap
      high = 10
      x = 0
      game_loop do
        high -= 1
        x = high.clamp(0, high - 20)
      end
    end

    assert_match(/can stop as it plays/, words)
    assert_match(/min argument must be less than or equal to max argument/, words)
  end

  def test_a_clamp_with_played_ends_in_the_iris_is_not_warned_of
    words = warnings_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      spotlight at: [120, 80], radius: 40, dark: 75
      iris_out frames: 4
      game_loop { iris_in frames: 4 if iris_shut? }
    end

    refute_match(/can stop as it plays/, words)
  end
end
