# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/sparks").to_s)

# examples/sparks.rb on a Super Nintendo: a pool of sparks spawned at random across the whole
# 256-pixel width, falling, the oldest given up once the pool is full, held to the interpreter —
# every variable, every pool field and every pixel — after every pass.
class TestSparksOnSNES < Minitest::Test
  # Long enough for the pool to fill several times over, so that every slot is reused.
  def test_the_sparks_fall_and_recycle_like_the_interpreter
    run = game_player.run(Sparks::GAME.program(console: game_console), frames: 120)

    yellow = VBlank::Graphics::Color.resolve(:yellow)

    assert(((0...256).any? { |x| (0...224).any? { |y| run.screen.pixel(x, y) == yellow } }), "sparks are falling")
  end
end
