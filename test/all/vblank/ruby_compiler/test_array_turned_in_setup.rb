# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array the game wrote, turned by `rotate` while the game is built (RubyCompiler::CoreEffects::ARRAY_SHAPE).
class TestArrayTurnedInSetup < Minitest::Test
  include RubyAnswers

  CASES = {
    "rotate by one" => proc { cells = [3, 5, 8]; k = m = 0; game_loop { k += 1; m = (m * 3) + cells.rotate[k % 3] } },
    "rotate by a number setup works out" => proc do
      cells = 3.times.flat_map { |turn| [1, 2, 3, 4].rotate(turn) }
      k = m = 0
      game_loop { k += 1; m = (m * 5) + cells[k % 12] }
    end,
    "rotate backwards" => proc { cells = [3, 5, 8]; m = 0; game_loop { m += cells.rotate(-1)[0] } },
    "rotate of Symbols" => proc { names = %i[a b c]; k = m = 0; game_loop { k += 1; m += names.rotate(1)[0] == :b ? k : 1 } }
  }.freeze

  CASES.each do |name, game|
    define_method(:"test_#{name.tr(' ', '_')}") { agrees(name, reads: %i[m], passes: 5, on: COMPILER, &game) }
  end
end
