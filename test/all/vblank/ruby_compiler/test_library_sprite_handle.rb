# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A sprite handle (DSL::Sprite, DSL::HardwareSprite) is written as game code, so the compiler walks
# its methods where a game calls them. Each test is a small game that does one thing with a sprite
# and plays it on the interpreter, asserting what the screen shows.
class TestLibrarySpriteHandle < Minitest::Test
  include CompiledGame

  RED = 0x001F

  private def red_at?(played, x, y) = played.screen.pixel(x, y).to_i == RED

  # A sprite is made by a verb that records trees of its own (`draw_initial`), called from library
  # code that is not walked: that code runs as Ruby, and so does what it calls.
  def test_a_sprite_made_above_the_loop_is_drawn
    program = compiled_game("MADE") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      sprite :block, at: [40, 40]
      game_loop { wait_vblank }
    end

    assert red_at?(game_player.run(program, frames: 3), 42, 42)
  end

  # A sprite of a bitmap screen is made the same way, and its first drawing is trees the handle
  # records (`save_and_draw_nodes`), not code the compiler walks.
  def test_a_sprite_of_a_bitmap_screen_made_above_the_loop_is_drawn
    program = compiled_game("BITMAPMADE") do
      screen :bitmap
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      hero = sprite :dot, at: [20, 20]
      game_loop do
        hero.move :right
        wait_vblank
      end
    end

    assert red_at?(game_player.run(program, frames: 4), 26, 24)
  end
end
