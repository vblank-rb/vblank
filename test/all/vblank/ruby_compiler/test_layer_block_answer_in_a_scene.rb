# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `layer(:name) { sprite ... }` answers what its block answers, in a scene as it does above the
# loop: the sprite, which the scene then moves.
class TestLayerBlockAnswerInAScene < Minitest::Test
  include CompiledProgram

  def test_a_sprite_made_in_a_layer_block_of_a_scene_is_handed_back
    program = compiled_program do
      screen :tiled
      image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
      layers :ground, :upper
      mode = 0
      scene(:room) do
        hero = layer(:upper) { sprite :guy, at: [4, 4] }
        hero.x = 20
      end
      game_loop do
        call({ 0 => :room }, number: mode)
        mode += 1 if pressed(:start) # a write, so that mode is a number the game keeps
      end
    end
    played = game_player.run(program, frames: 3)

    assert_equal 20, played.sprites(:guy).first.x
  end
end
