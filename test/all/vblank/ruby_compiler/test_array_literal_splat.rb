# frozen_string_literal: true

require "test_helper"

# `[*first, 3]` spreads an Array the build knows into a written-out Array.
class TestArrayLiteralSplat < Minitest::Test
  def test_a_known_array_spreads_into_a_written_out_one
    game = VBlank.game("SPLAT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      first = [10, 20]
      total = var :total, 0
      game_loop do
        both = [*first, 3, *[4]]
        total = both[0] + both[1] + both[2] + both[3] + both.size
      end
    end

    assert_equal 10 + 20 + 3 + 4 + 4, game_player.run(game.program, frames: 2)[:total]
  end
end
