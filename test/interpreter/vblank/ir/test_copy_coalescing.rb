# frozen_string_literal: true

require "test_helper"

# IR::CopyCoalescing on a hand-built program that changes between two questions, as it does while
# one group of copies after another is made one.
class TestCopyCoalescing < Minitest::Test
  include VBlank::IR::Build

  def test_a_read_added_to_a_routine_after_a_question_is_seen_by_the_next
    other = func(:other, add(:total, int(1)))
    _, coalescing = answering_program(other)
    assert_equal 1, coalescing.reads_after_calls([%i[first __kept_1]]).size

    added = add(:total, var_ref(:__kept_1))
    other.add_child(added)
    coalescing.index_added_lines([added])

    assert_nil coalescing.reads_after_calls([%i[first __kept_1]])
  end

  def test_a_read_added_to_the_program_after_a_question_is_seen_by_the_next
    program, coalescing = answering_program
    coalescing.reads_after_calls([%i[first __kept_1]])

    added = add(:total, var_ref(:__kept_1))
    program.add_child(added)
    coalescing.index_added_lines([added])

    assert_nil coalescing.reads_after_calls([%i[first __kept_1]])
  end

  def test_a_routine_taken_out_of_the_program_reads_nothing
    program, coalescing = answering_program(func(:gone, add(:total, var_ref(:__kept_1))))
    assert_nil coalescing.reads_after_calls([%i[first __kept_1]])

    program.children.delete_if { |node| node.kind == :func && node.name == :gone }

    assert_equal 1, coalescing.reads_after_calls([%i[first __kept_1]]).size
  end

  private

  # A routine that answers, the one line that reads the answer, after its call, and +others+.
  def answering_program(*others)
    asks = call(:first)
    program = program(func(:first, set(:__kept_1, int(3))), *others,
                      func(:asker, asks, add(:total, var_ref(:__kept_1))))
    [program, VBlank::IR::CopyCoalescing.new(program, { first: [asks] })]
  end
end
