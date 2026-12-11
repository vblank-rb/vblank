# frozen_string_literal: true

require "test_helper"

require "stringio"

# What the Advance's cartridge bytes say of a game's program held in one tree (Cartridge::EvaluatedGame).
class TestEvaluatedGameOnTheAdvance < Minitest::Test
  # Sharing one tree is only safe while nothing rewrites what it is handed. A cartridge
  # built after the tree has been round the interpreter and the cost report must be the
  # cartridge built from a tree nobody touched.
  def test_a_game_builds_the_same_cartridge_after_something_has_read_its_program
    fresh = a_small_game.build_rom(out: StringIO.new, err: StringIO.new)

    read = a_small_game
    game_player.run(read.program, frames: 4)
    VBlank::IR::GlyphUsage.footprint(read.program)

    assert_equal fresh.buffer, read.build_rom(out: StringIO.new, err: StringIO.new).buffer
  end

  private def a_small_game
    VBlank.game("SMALL", consoles: %i[gba], code: "ZSML", maker: "01") do
      screen :bitmap
      x = 10
      game_loop do
        clear_screen :black
        draw_rect_at x, 40, 20, 20, :green
        x += 1
      end
    end
  end
end
