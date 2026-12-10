# frozen_string_literal: true

require "test_helper"

# A status bar's `move_to`, written as game code in the library (`self.top = row`, where `top` is a
# reader that answers the bar's number and the bar has no writer of that name).
class TestStatusBarAsWritten < Minitest::Test
  private def bar_tops(frames)
    program = VBlank.game("BARTOPS", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      step = 0
      seen = 0
      game_loop do
        bar.move_to bar.top - 10 if step > 1
        seen = bar.top
        step += 1
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
    tops = []
    run = game_player
    run.each_vblank { tops << run[:seen] }
    run.run(program, frames: frames)
    tops
  end

  # The rewritten front end gives the same rows, from a bar's top 100 on the Advance.
  def test_a_bar_moved_in_the_loop_keeps_the_row_it_was_moved_to
    start = described_game_console.screen_height - 16

    assert_equal [start, start, start - 10, start - 20, start - 30, start - 40], bar_tops(7).last(6)
  end
end
