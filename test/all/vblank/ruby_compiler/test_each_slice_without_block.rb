# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `each_slice(n)` given no block, on an Array the game wrote, cuts it into rows of n, so `map`
# after it works on each row as Ruby does.
class TestEachSliceWithoutBlock < Minitest::Test
  include CompiledProgram

  def test_map_after_each_slice_walks_each_row
    program = compiled_program do
      screen :bitmap
      cells = [1, 0, 0, 1, 1, 1]
      rows = 0
      game_loop do
        rows = cells.each_slice(3).map { |row| row.sum }.size
        fill_rect 0, 0, 4, 4, :white if rows == 2
      end
    end
    screen = game_player.run(program, frames: 2).screen

    assert_equal VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white)), screen.pixel(0, 0)
  end
end
