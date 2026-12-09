# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A number tested to be 0 or more, divided by a number written in the program, builds the console's plain divide
# (`:floors_of_nonnegatives`) and not the remainder taken off first.
class TestFloorsOfNonnegativesCost < Minitest::Test
  include RubyAnswers

  def test_a_divide_under_a_test_of_0_or_more_takes_no_remainder
    assert_equal 0, remainders(built_program(:compiled, &digits_game))
  end

  def test_a_divide_of_a_number_not_tested_keeps_the_remainder
    assert_equal 1, remainders(built_program(:compiled, &untested_game))
  end

  def test_with_the_shortcut_off_the_remainder_stays
    off = VBlank::RubyCompiler::Shortcuts.without(:floors_of_nonnegatives)

    assert_equal 1, remainders(built_program(:compiled, shortcuts: off, &digits_game))
  end

  private

  def remainders(program) = program.walk.count { |node| node.kind == :binop && node.op == :% }

  def digits_game
    proc do
      steps = 0
      out = 0
      game_loop do
        steps += 1
        out = steps / 10 if steps >= 10
      end
    end
  end

  def untested_game
    proc do
      steps = 0
      out = 0
      game_loop do
        steps -= 1
        out = steps / 10
      end
    end
  end
end
