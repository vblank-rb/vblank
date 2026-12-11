# frozen_string_literal: true

require "test_helper"
require "fixtures/own_struct_games"

# A constant a game's block gives a value is set in the module the block is written in. Ruby
# refuses that in a Ractor that did not make the module, so these tests play on the main one.
class TestStructMadeInAGameBlock < Minitest::Test
  runs_on_the_main_ractor! # a worker cannot set a constant of a module the main Ractor made

  # `Spark = Struct.new(...)` in the game block makes a class for that build alone: building it
  # twice warns of no constant set twice, and leaves no constant behind.
  def test_a_struct_the_game_block_makes_is_its_own_on_every_build
    original = $stderr
    $stderr = StringIO.new
    falls = Array.new(2) do
      player = game_player
      player.run(OwnStructGames::FALLING.program(console: VBlank::Testing.console), frames: 3)
      ys = player.list(:own_struct_games_spark_room_y)
      player.list(:sparks).map { |slot| ys.fetch(slot) }
    end
    warned = $stderr.string
    $stderr = original

    assert_equal [[3], [3]], falls
    refute_match(/already initialized/, warned)
    refute OwnStructGames.const_defined?(:Spark, false)
  end
end
