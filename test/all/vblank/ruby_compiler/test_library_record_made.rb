# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A record of VBlank's own (a Data) made by game code from numbers the game works out.
class TestLibraryRecordMade < Minitest::Test
  include RubyAnswers

  def test_a_map_cell_made_from_a_number_the_game_works_out
    agrees("MapCell::Cell.new(tile: total + 1, bank: 1).tile", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      game_loop { total = VBlank::Original::MapCell::Cell.new(tile: (total & 0xFF) + 1, bank: 1).tile }
    end
  end

  def test_a_map_cell_made_in_a_lambda_the_loop_calls
    agrees("a lambda making a Cell", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      cell = ->(at) { VBlank::Original::MapCell::Cell.new(tile: at + 100, bank: 1) }
      game_loop { total = cell.call(total & 0xF).tile }
    end
  end
end
