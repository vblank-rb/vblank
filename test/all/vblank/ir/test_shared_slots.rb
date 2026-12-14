# frozen_string_literal: true

require "test_helper"

# IR::SharedSlots.share! on programs built by hand.
class TestSharedSlots < Minitest::Test
  include VBlank::IR::Build

  SharedSlots = VBlank::IR::SharedSlots

  def test_nothing_is_shared_when_the_program_has_no_answer_for_what_is_outside_the_main_flow
    tree = program(set(:a, int(1)), set(:b, var_ref(:a)), set(:c, int(2)), set(:d, var_ref(:c)), halt)

    assert_empty SharedSlots.share!(tree, %i[a b c d], nil) { |_name| [nil, nil] }
  end

  def test_two_copies_that_are_never_alive_together_share_one_variable
    tree = program(set(:a, int(1)), set(:b, var_ref(:a)), set(:c, int(2)), set(:d, var_ref(:c)), halt)

    dropped = SharedSlots.share!(tree, %i[a c], Set.new) { |_name| [nil, nil] }

    assert_equal 1, dropped.size
  end

  # A copy set and last read with no call and no wait between is alive while no other routine runs, so it can share a
  # variable with one of a routine that calls its routine, or that its routine calls: they are never alive together.
  private def share_in_a_run(tree, names) = SharedSlots.share!(tree, names, Set.new) { |_name| [nil, nil] }

  def test_copies_with_no_call_between_their_lines_share_a_variable_across_routines_that_call_each_other
    tree = program(
      func(:inner, set(:__kept_2, int(9)), set(:b, var_ref(:__kept_2))),
      func(:outer, set(:__kept_1, int(5)), set(:a, var_ref(:__kept_1)), call(:inner)),
      loop_(wait_vblank, call(:outer))
    )

    assert_equal 1, share_in_a_run(tree, %i[__kept_1 __kept_2]).size
    run = VBlank::IR::Backends::Reference.new.run(tree, frames: 3)
    assert_equal [5, 9], [run[:a], run[:b]]
  end

  def test_a_copy_with_no_call_between_its_lines_shares_with_the_main_flows
    tree = program(
      func(:inner, set(:__kept_2, int(9)), set(:b, var_ref(:__kept_2))),
      loop_(set(:__kept_1, int(5)), set(:a, var_ref(:__kept_1)), call(:inner), wait_vblank)
    )

    assert_equal 1, share_in_a_run(tree, %i[__kept_1 __kept_2]).size
    run = VBlank::IR::Backends::Reference.new.run(tree, frames: 3)
    assert_equal [5, 9], [run[:a], run[:b]]
  end

  def test_a_copy_kept_across_a_call_shares_with_no_copy_of_a_routine_that_runs_in_the_call
    tree = program(
      func(:inner, set(:__kept_2, int(9)), set(:b, var_ref(:__kept_2))),
      func(:outer, set(:__kept_1, int(5)), call(:inner), set(:a, var_ref(:__kept_1))),
      func(:other, set(:__kept_3, int(7)), set(:c, var_ref(:__kept_3))),
      loop_(wait_vblank, call(:outer), call(:other))
    )

    assert_equal [:__kept_3], share_in_a_run(tree, %i[__kept_1 __kept_2 __kept_3]), "only the two with no call between"
    run = VBlank::IR::Backends::Reference.new.run(tree, frames: 3)
    assert_equal [5, 9, 7], [run[:a], run[:b], run[:c]]
  end

  def test_a_copy_read_after_a_call_that_ends_its_loop_shares_with_no_copy_the_call_makes
    tree = program(
      func(:inner, set(:__kept_2, int(9)), set(:b, var_ref(:__kept_2))),
      func(:outer, set(:__kept_1, int(5)),
           repeat(int(3), :i, set(:a, var_ref(:__kept_1)), call(:inner))),
      loop_(wait_vblank, call(:outer))
    )

    share_in_a_run(tree, %i[__kept_1 __kept_2])

    assert_equal 5, VBlank::IR::Backends::Reference.new.run(tree, frames: 3)[:a]
  end

  def test_a_routine_that_calls_itself_keeps_its_copy_whole_across_the_recursion
    tree = program(
      func(:down, set(:__kept_1, var_ref(:n)), set(:n, binop(:-, var_ref(:n), int(1))),
           if_(binop(:>, var_ref(:n), int(0)), call(:down)), add(:sum, var_ref(:__kept_1))),
      func(:flat, set(:__kept_2, int(1)), add(:sum, var_ref(:__kept_2))),
      set(:n, int(3)),
      loop_(wait_vblank, call(:down), call(:flat))
    )

    before = VBlank::IR::Backends::Reference.new.run(tree, frames: 1)[:sum]
    share_in_a_run(tree, %i[__kept_1 __kept_2])

    assert_equal before, VBlank::IR::Backends::Reference.new.run(tree, frames: 1)[:sum]
  end
end
