# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A setup local that holds the Array a constant names, given another Array as the game plays, leaves the constant its Array.
class TestArrayHeldByConstant < Minitest::Test
  include RubyAnswers

  # The constant is an Array the game changes, which a constant declared in a test file is not: it is frozen where it is
  # declared, and a Ractor may read none that is not. Declared outside the test folder and read on this Ractor alone.
  runs_on_the_main_ractor!

  Object.class_eval("AnswerMutableKept = [1, 2, 3]", File.join(Dir.tmpdir, "answer_mutable_kept.rb"), 1) unless Object.const_defined?(:AnswerMutableKept)

  def test_a_started_over_array_that_a_constant_also_names
    agrees("xs = AnswerMutableKept; xs = Array.new", reads: %i[a b], passes: 12, on: COMPILER) do
      AnswerMutableKept.replace([1, 2, 3])
      xs = AnswerMutableKept
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 6
        xs = Array.new(capacity: 8) if a % 3 == 0
        b = ((b * 3) + xs.sum + AnswerMutableKept.sum) % 10_007
      end
    end
  end
end
