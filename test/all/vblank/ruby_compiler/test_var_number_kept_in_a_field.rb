# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `var` line's number kept in a field of the game block or of a part, then given another number
# there. In Ruby the field holds the number and the `var` local keeps its own, so the game changes
# the field alone (RubyCompiler::VarCopies).
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestVarNumberKeptInAField < Minitest::Test
  include RubyAnswers

  def test_the_game_blocks_field_given_another_number_leaves_the_var_alone
    agrees("x = var :x, 3; @held = x; @held = 5", reads: %i[x h], passes: 3) do
      x = var(:x, 3)
      @held = x
      h = 0
      game_loop do
        @held = 5
        h = @held
      end
    end
  end
end
