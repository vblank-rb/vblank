# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# The order the interpreter, the answer key, fills the faces of shapes sorted together.
class TestRunFillOrder < Minitest::Test
  include CompiledGame

  # Takes each face as it is filled, and notes its picture's color.
  class Noted
    attr_reader :colors

    def initialize = @colors = []
    def fill_face(_screen, pixels:, **) = @colors << pixels.getbyte(0)
  end

  # Two cards apart, as far from the eye as each other, are filled in the order written.
  def test_shapes_at_the_same_distance_are_filled_in_the_order_written
    %i[red blue].permutation do |first, second|
      program = compiled_game("LEVEL") do
        screen :bitmap, tear_free: true
        %i[red blue].each do |color|
          place(color) { face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: color }
        end
        eye = viewer :eye, at: [0.0, 0.0, -4.0]
        spots = { first => -2.0, second => 2.0 }
        game_loop do
          clear_screen :black
          spots.each { |color, x| draw_place color, seen_by: eye, at: [x, 0.0, 0.0] }
        end
      end
      noted = Noted.new
      VBlank::IR::Backends::Reference.new.fill_faces_with(noted).run(program, frames: 2)

      assert_equal [first, second].map { |color| VBlank::Testing.shown(color) & 0xFF }, noted.colors.first(2)
    end
  end
end
