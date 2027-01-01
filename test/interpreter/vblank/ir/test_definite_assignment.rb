# frozen_string_literal: true

require "test_helper"

# IR::DefiniteAssignment on hand-built routines: how many ways through one routine it follows.
# Each local that holds one of two numbers, and that an `if` tests, doubles them.
class TestDefiniteAssignment < Minitest::Test
  include VBlank::IR::Build

  def test_a_routine_with_64_ways_through_is_followed
    assert set_before_read?(*set_locals(6), *test_locals(6), set(:answer, int(1)))
  end

  def test_a_routine_with_more_than_64_ways_through_is_given_up_on
    refute set_before_read?(*set_locals(7), *test_locals(7), set(:answer, int(1)))
  end

  def test_a_local_that_no_test_reads_doubles_nothing
    assert set_before_read?(*set_locals(16), set(:answer, int(1)))
  end

  def test_nothing_is_followed_once_the_variable_is_set
    assert set_before_read?(set(:answer, int(1)), *set_locals(16), *test_locals(16))
  end

  private

  # Lines that leave each of +count+ locals holding 0 or 1.
  def set_locals(count)
    Array.new(count) do |at|
      [set(local(at), int(0)), if_(binop(:>, var_ref(:score), int(at)), set(local(at), int(1)))]
    end.flatten
  end

  def test_locals(count) = Array.new(count) { |at| if_(binop(:==, var_ref(local(at)), int(1)), add(:total, int(at))) }

  def local(at) = :"__held_#{at}"

  def set_before_read?(*lines)
    flags = Set.new(0...16) { |at| local(at) }
    VBlank::IR::DefiniteAssignment.new(func(:routine, *lines), flags: flags).set_before_read?(:answer)
  end
end
