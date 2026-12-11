# frozen_string_literal: true

require "test_helper"

# A `mark` made in `drawing_for_local_player` and kept in a local the loop reads: the mark
# is a handle setup made, as a sprite is, and a game that only keeps it builds.
class TestMarkKeptInALocal < Minitest::Test
  def test_a_local_holding_a_mark_builds_and_the_game_plays
    program = VBlank.game("MARKKEPT", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:square, "#" => :red) { "########\n" * 8 }
      square = sprite :square, at: [40, 40]
      marker = nil
      drawing_for_local_player { |_me| marker = mark(over: square, with: :square) }
      ticks = var :ticks, 0
      game_loop do
        ticks += 1 unless marker.nil?
      end
    end.program(console: game_console)
    run = game_player
    run.run(program, frames: 3)

    assert_operator run[:ticks], :>=, 1
  end
end
