# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A `var` line in a scene body names a game variable, and a write to it under a test changes that
# variable, as the same write on its own line does.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestVarWrittenUnderATestInAScene < Minitest::Test
  include CompiledProgram

  def test_a_write_under_a_test_changes_the_variable
    program = compiled_program do
      mode = var :mode, :level
      scene :level do
        hp = var :hp, 5
        seen = var :seen, 0
        seen += 1
        hp = 9 if seen > 1
      end
      game_loop { call mode }
    end

    assert_equal [9, 3], game_player.run(program, frames: 3).then { |run| [run[:hp], run[:seen]] }
  end
end
