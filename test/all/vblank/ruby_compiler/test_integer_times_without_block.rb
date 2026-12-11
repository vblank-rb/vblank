# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `times` with no block on a whole number the game wrote is the numbers below it, as Ruby answers:
# `to_h` and `map` of them work out a Hash or a list while the game is built.
class TestIntegerTimesWithoutBlock < Minitest::Test
  include CompiledProgram

  def test_to_h_of_times_is_the_hash_of_its_numbers
    expected = 3.times.to_h { |k| [k, (k + 1) * 8] }
    program = compiled_program do
      screen :bitmap
      count = 3
      game_loop do
        marks = count.times.to_h { |k| [k, (k + 1) * 8] }
        fill_rect marks[0], 0, 4, 4, :white
        fill_rect marks[2], 8, 4, 4, :white
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(expected[0], 0)
    assert_equal white, screen.pixel(expected[2], 8)
  end
end
