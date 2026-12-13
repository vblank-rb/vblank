# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A turning background's size, written the ways a game writes it, built on the compiler. The line
# that declares the background gives its size at power-on, and a line after it is a write the pass
# makes (DSL::Background#scale), so the compiler must tell the two apart as the library does.
class TestBackgroundScale < Minitest::Test
  include RubyAnswers

  MARKED_ROW = Array.new(32) { |r| Array.new(32) { |c| (r + c).even? ? "L" : "D" }.join }.freeze

  # The screen after a few passes of a game that writes the size with +writing+, on the compiler.
  private def screen_after_writing(&writing)
    program = built_program(:compiled) do
      screen :rotozoom
      image :light, "#" => :white do "########\n" * 8 end
      image :dark, "#" => :blue do "########\n" * 8 end
      tiles :checker, "L" => :light, "D" => :dark
      board = background(:board, tiles: :checker, map: MARKED_ROW).turns_around(40, 80)
      writing.call(board)
      game_loop { wait_vblank }
    end
    game_player.run(program, frames: 4).screen.shown
  end

  def test_the_size_set_by_a_writer_is_the_size_the_method_sets
    by_method = screen_after_writing { |board| board.scale(2.0) }
    by_writer = screen_after_writing { |board| board.scale = 2.0 }

    assert_equal by_method, by_writer
    refute_equal screen_after_writing { |_board| nil }, by_method, "the size had no effect"
  end

  def test_the_size_written_on_the_declaring_line_is_the_size_at_power_on
    chained = built_program(:compiled) do
      screen :rotozoom
      image :light, "#" => :white do "########\n" * 8 end
      image :dark, "#" => :blue do "########\n" * 8 end
      tiles :checker, "L" => :light, "D" => :dark
      background(:board, tiles: :checker, map: MARKED_ROW).turns_around(40, 80).scale(2.0)
      game_loop { wait_vblank }
    end
    separate = screen_after_writing { |board| board.scale(2.0) }

    assert_equal separate, game_player.run(chained, frames: 4).screen.shown
  end
end
