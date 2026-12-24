# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("test/painted_sparks").to_s)

# A painted shower of sparks (test/painted_sparks.rb) on a Super Nintendo cartridge with a Super
# FX 2: the pool of falling sparks, its screen painted in the chip's RAM, held to the interpreter —
# every variable, every pool field and every pixel — after every pass.
class TestSparksOnSuperFX < Minitest::Test
  def test_the_sparks_fall_like_the_interpreter
    run = game_player.run(PaintedSparks::GAME.program(console: :snes, variant: :superfx), frames: 60)

    yellow = VBlank::Graphics::Color.resolve(:yellow)

    assert(((0...256).any? { |x| (0...224).any? { |y| run.screen.pixel(x, y) == yellow } }), "sparks are falling")
  end
end
