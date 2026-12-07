# frozen_string_literal: true

require "test_helper"
require "fixtures/compiled_split_game"
require "fixtures/compiled_relative_game"
require "fixtures/compiled_front_door_game"

# A file a game brings in with VBlank.require_game_file is read by the front end the game names, even where the game
# names it below that line.
class TestRequireGameFile < Minitest::Test
  def test_a_file_brought_in_above_a_compiled_game_is_the_compiler_s
    played = game_player.run(CompiledSplitGame.game.program(console: game_console), frames: 3)

    assert_equal 6, played[:m]
  end

  def test_game_variables_in_a_file_brought_in_with_require_relative_above_a_compiled_game_is_the_compiler_s
    played = game_player.run(CompiledRelativeGame.game.program(console: game_console), frames: 3)

    assert_equal 9, played[:m]
  end

  def test_game_variables_in_a_part_a_front_door_brings_in_before_the_file_declaring_a_compiled_game_is_the_compiler_s
    played = game_player.run(CompiledFrontDoorGame.game.program(console: game_console), frames: 3)

    assert_equal 12, played[:m]
  end
end
