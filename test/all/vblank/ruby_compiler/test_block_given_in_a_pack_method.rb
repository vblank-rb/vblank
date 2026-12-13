# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A method of a game's own pack (`uses`) asks `block_given?`, as any Ruby method may, and the
# answer is whether the call gave a block.
module BlockGivenPack
  def counted(by)
    by += yield(by) if block_given?
    by
  end
end

class TestBlockGivenInAPackMethod < Minitest::Test
  include CompiledProgram

  def test_block_given_answers_for_the_call
    program = compiled_program do
      uses BlockGivenPack
      plain = 0
      with_block = 0
      game_loop do
        plain = counted(1)
        with_block = counted(2) { |n| n * 10 }
      end
    end
    run = game_player.run(program, frames: 2)

    assert_equal [1, 22], [run[:plain], run[:with_block]]
  end
end
