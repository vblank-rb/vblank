# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A loop that makes a sprite on each round makes that many sprites, however long it is: Ruby makes
# one for every round, so the game has a place for each, not one for the loop.
class TestSpritesMadeInALongLoop < Minitest::Test
  include CompiledProgram

  private def sprites_of(rounds, scene: false)
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      if scene
        scene(:play) { rounds.times { |i| sprite :dot, at: [i % 30 * 8, i / 30 * 8] } }
        where = 0
        game_loop do
          call({ 0 => :play }, number: where)
          where += 1 if pressed(:start) # a write, so that where is a number the game keeps
        end
      else
        rounds.times { |i| sprite :dot, at: [i % 30 * 8, i / 30 * 8] }
        game_loop { wait_vblank }
      end
    end
    program.walk.count { |node| node.kind == :object }
  end

  def test_a_loop_past_sixty_four_rounds_makes_a_sprite_for_each
    assert_equal [64, 65, 200], [64, 65, 200].map { |rounds| sprites_of(rounds) }
  end

  def test_the_same_in_a_scene
    assert_equal 100, sprites_of(100, scene: true)
  end
end
