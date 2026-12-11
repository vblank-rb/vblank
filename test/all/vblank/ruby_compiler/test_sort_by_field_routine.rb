# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `sort_by!` of an Array of Structs by one field of numbers is a routine of its own for the line,
# named for the Array and the line, so a profile lists what it costs. The order is Ruby's.
class TestSortByFieldRoutine < Minitest::Test
  include CompiledProgram

  Spot = Struct.new(:x, :y)

  def test_sort_by_one_field_is_one_routine_and_puts_things_in_ruby_order
    program = compiled_program do
      screen :bitmap
      spots = Array.new(capacity: 4)
      [[3, 30], [1, 10], [4, 20], [2, 10]].each { |x, y| spots << Spot.new(x, y) }
      game_loop do
        spots.sort_by! { |s| s.y }
        spots.each_with_index { |s, at| fill_rect s.x * 8, at * 8, 4, 4, :white }
      end
    end
    routines = program.walk.select { |node| node.kind == :func }.map { |node| node.name.to_s }

    assert_equal 1, routines.count { |name| name.match?(/\A__sort_spots__line_\d+__by_y_up\z/) }
    assert_equal [1, 2, 4, 3], marks_down_the_screen(program)
  end

  # The number each row's mark stands for: its left edge over eight.
  private def marks_down_the_screen(program)
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))
    Array.new(4) { |at| (0...48).find { |x| screen.pixel(x, at * 8) == white } / 8 }
  end
end
