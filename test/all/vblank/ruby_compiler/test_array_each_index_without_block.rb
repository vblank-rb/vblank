# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `each_index` of an Array with no block is the Array's indexes, as Ruby answers: `map` of them
# works out a list of names or numbers while the game is built.
class TestArrayEachIndexWithoutBlock < Minitest::Test
  include CompiledProgram

  STEPS = [%i[a b], %i[c d], %i[e f]].freeze

  def test_map_of_each_index_is_the_indexes_mapped
    expected = STEPS.each_index.map { |n| (n + 1) * 10 }
    program = compiled_program do
      screen :bitmap
      steps = [%i[a b], %i[c d], %i[e f]]
      game_loop do
        marks = steps.each_index.map { |n| (n + 1) * 10 }
        fill_rect marks[0], 0, 4, 4, :white
        fill_rect marks[2], 8, 4, 4, :white
      end
    end
    interpreter = game_player.run(program, frames: 2)

    assert_equal expected.first, 10
    assert_equal VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white)), interpreter.screen.pixel(expected[0], 0)
    assert_equal VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white)), interpreter.screen.pixel(expected[2], 8)
  end
end
