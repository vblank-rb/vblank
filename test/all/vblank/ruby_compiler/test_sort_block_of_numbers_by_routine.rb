# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `sort!` of an Array of numbers given the block that compares them in Ruby's own order, or the
# other way round, is the Array's own sort routine, one for the line, as `sort!` with no block is.
# A profile names that routine, and a sort written out as statements costs several times more.
class TestSortBlockOfNumbersByRoutine < Minitest::Test
  include CompiledProgram

  def test_biggest_first_block_sorts_by_one_routine_for_the_line
    program = compiled_program do
      screen :bitmap
      scores = [3, 1, 5, 2, 4]
      game_loop do
        scores.sort! { |a, b| b <=> a }
        scores.each_with_index { |score, at| fill_rect score * 8, at * 8, 4, 4, :white }
      end
    end

    assert_equal 1, sort_routines(program).count { |name| name.end_with?("__by_item_down") }
    assert_equal [5, 4, 3, 2, 1], marks_down_the_screen(program)
  end

  def test_smallest_first_block_sorts_by_one_routine_for_the_line
    program = compiled_program do
      screen :bitmap
      scores = [3, 1, 5, 2, 4]
      game_loop do
        scores.sort! { |a, b| a <=> b }
        scores.each_with_index { |score, at| fill_rect score * 8, at * 8, 4, 4, :white }
      end
    end

    assert_equal 1, sort_routines(program).count { |name| name.end_with?("__by_item_up") }
    assert_equal [1, 2, 3, 4, 5], marks_down_the_screen(program)
  end

  # The routines the build made to sort an Array (Messages::MadeNames `array_sort`).
  private def sort_routines(program)
    program.walk.select { |node| node.kind == :func }.map { |node| node.name.to_s }.grep(/\A__sort_scores__line_\d+__by_/)
  end

  # The number each row's mark stands for: its left edge over eight.
  private def marks_down_the_screen(program)
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))
    Array.new(5) { |at| (0...48).find { |x| screen.pixel(x, at * 8) == white } / 8 }
  end
end
