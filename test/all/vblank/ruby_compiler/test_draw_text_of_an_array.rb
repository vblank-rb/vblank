# frozen_string_literal: true

require "test_helper"

# An Array of character codes the game changes, handed to `draw_text` on a painted screen: the
# words it holds are drawn a letter at a time, as the game plays.
class TestDrawTextOfAnArray < Minitest::Test
  WHITE = 0x7FFF

  private def lit_in(program, columns, row)
    screen = game_player.run(program, frames: 3).screen
    columns.any? { |x| (row...(row + 8)).any? { |y| screen.pixel(x, y) == WHITE } }
  end

  private def name_game(codes)
    VBlank.game("ARRTEXT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      name = Array.new(capacity: 8)
      codes.each { |code| name << code }
      game_loop do
        clear_screen :black
        name[0] = name[0]
        draw_text name, 20, 30, :white
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  def test_a_changing_array_of_codes_is_drawn_as_words
    assert lit_in(name_game([72, 73]), 20...40, 30), "HI drew nothing"
  end
end
