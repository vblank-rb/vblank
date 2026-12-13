# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A sprite handle's `scale` is written as game code and walked by the compiler. Only a console
# whose sprites turn and resize plays it: the Advance's (the Color's are made of 8 by 8 pieces).
class TestLibrarySpriteScaleOnTheAdvance < Minitest::Test
  include CompiledGame

  RED = 0x001F

  private def red_at?(played, x, y) = played.screen.pixel(x, y).to_i == RED

  # `scale` writes through a reader (`self.scale_value = size`) that has no writer of its own.
  def test_a_sprite_scaled_above_the_loop_covers_more_of_the_screen
    program = compiled_game("SCALED") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      block = sprite :block, at: [40, 40]
      block.scale 2.0
      game_loop { wait_vblank }
    end
    played = game_player.run(program, frames: 3)

    assert red_at?(played, 42, 42)
    assert red_at?(played, 37, 37), "the scaled sprite reaches above and left of the eight pixels it was drawn in"
  end

  def test_a_sprite_scaled_in_the_loop_covers_more_of_the_screen
    program = compiled_game("SCALEDLOOP") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      block = sprite :block, at: [40, 40]
      game_loop do
        block.scale 2.0
        wait_vblank
      end
    end

    assert red_at?(game_player.run(program, frames: 4), 37, 37)
  end
end
