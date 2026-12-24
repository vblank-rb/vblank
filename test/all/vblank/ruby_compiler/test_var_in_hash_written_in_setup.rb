# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Hash of `var` lines, written above the game loop as it is inside it: the item is the game's
# variable, and the number written reaches the game.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestVarInHashWrittenInSetup < Minitest::Test
  include RubyAnswers

  def test_a_var_held_in_a_hash_is_written_above_the_loop
    player = played_game(2, :compiled) do
      readings = %i[filled length].to_h { |name| [name, var(name, 0)] }
      items = list :items, capacity: 8
      repeat(5) { |i| items.push i }
      readings[:filled] = items.length
      readings[:length] = items.length + 1
      game_loop { wait_vblank }
    end

    assert_equal [5, 6], [player[:filled], player[:length]]
  end

  def test_a_var_held_in_a_hash_is_written_in_the_loop
    player = played_game(3, :compiled) do
      readings = %i[count].to_h { |name| [name, var(name, 0)] }
      game_loop { readings[:count] += 1 }
    end

    assert_equal 3, player[:count]
  end
end
