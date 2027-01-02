# frozen_string_literal: true

require "test_helper"
require "open3"

# IR::Node#operand_nodes is asked of every node by pass after pass of every reading of a game, so
# what it makes on the way to its answer is a large part of what a build collects as garbage.
class TestOperandNodesCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Objects made by 1,000 asks of a line with two values and 1,000 of a number, which has none,
  # counted in a Ruby of its own where nothing else allocates.
  COUNT_OBJECTS_MADE = <<~SCRIPT
    require "vblank"
    build = VBlank::IR::Build
    number = build.int(1)
    sum = build.binop(:+, build.int(1), build.int(2))
    abort "not the values" unless sum.operand_nodes == [sum.lhs, sum.rhs] && number.operand_nodes == []
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    1000.times do
      sum.operand_nodes
      number.operand_nodes
    end
    puts GC.stat(:total_allocated_objects) - before
  SCRIPT

  def test_asking_a_line_for_its_values_makes_the_answer_and_little_else
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_OBJECTS_MADE)

    assert_predicate status, :success?, output
    # One Array an ask, and a little for the walk over the fields. Flattening and filtering each
    # field's value made several Arrays a value besides.
    assert_operator output.lines.last.to_i, :<, 3000, "an ask made Arrays on the way to its answer"
  end
end
