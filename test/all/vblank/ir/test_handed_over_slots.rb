# frozen_string_literal: true

require "test_helper"

# Numbers one routine hands to another, as an argument or as a result (IR::HandedOverSlots). Two of them share
# one variable only where no routine that names one can run inside a run of the routine that owns the other,
# and each is set before it is read every time its owner runs.
class TestHandedOverSlots < Minitest::Test
  include VBlank::IR::Build

  SharedSlots = VBlank::IR::SharedSlots

  private def shared(tree, names) = SharedSlots.share!(tree, names, Set.new) { |_name| [nil, nil] }

  def test_two_arguments_of_routines_that_cannot_run_inside_each_other_share_one_variable
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    assert_equal 1, shared(tree, %i[arg_a arg_b]).size
  end

  def test_two_results_of_routines_that_cannot_run_inside_each_other_share_one_variable
    tree = program(func(:make_a, set(:res_a, int(1))),
                   func(:make_b, set(:res_b, int(2))),
                   func(:run_a, call(:make_a), set(:out_a, var_ref(:res_a))),
                   func(:run_b, call(:make_b), set(:out_b, var_ref(:res_b))),
                   call(:run_a), call(:run_b), halt)

    assert_equal 1, shared(tree, %i[res_a res_b]).size
  end

  def test_two_arguments_of_one_routine_do_not_share
    tree = program(func(:use, set(:out, var_ref(:arg_a)), set(:out, var_ref(:arg_b))),
                   func(:run, set(:arg_a, int(1)), set(:arg_b, int(2)), call(:use)),
                   call(:run), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_an_argument_and_one_of_a_routine_the_first_routine_calls_do_not_share
    tree = program(func(:use_inner, set(:out_b, var_ref(:arg_b))),
                   func(:run_inner, set(:arg_b, int(2)), call(:use_inner)),
                   func(:use_a, call(:run_inner), set(:out_a, var_ref(:arg_a))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   call(:run_a), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_two_arguments_handed_to_one_routine_do_not_share
    tree = program(func(:use, set(:out, var_ref(:arg_a)), set(:out, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use)),
                   func(:run_b, set(:arg_b, int(2)), call(:use)),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_a_result_the_callee_sets_on_one_path_only_is_not_shared
    branch = if_(var_ref(:cond), set(:res_a, int(1)))
    tree = program(func(:make_a, branch),
                   func(:make_b, set(:res_b, int(2))),
                   func(:run_a, call(:make_a), set(:out_a, var_ref(:res_a))),
                   func(:run_b, call(:make_b), set(:out_b, var_ref(:res_b))),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[res_a res_b])
  end

  def test_a_result_the_callee_sets_in_both_arms_is_shared
    branch = if_(var_ref(:cond), set(:res_a, int(1)))
    branch.else = else_(set(:res_a, int(3)))
    tree = program(func(:make_a, branch),
                   func(:make_b, set(:res_b, int(2))),
                   func(:run_a, call(:make_a), set(:out_a, var_ref(:res_a))),
                   func(:run_b, call(:make_b), set(:out_b, var_ref(:res_b))),
                   call(:run_a), call(:run_b), halt)

    assert_equal 1, shared(tree, %i[res_a res_b]).size
  end

  def test_an_argument_the_main_flow_can_reach_unset_is_not_shared
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), call(:use_a), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_a_number_kept_from_one_run_to_the_next_is_not_shared
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, call(:use_a), set(:arg_a, int(1))),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_an_argument_of_a_routine_that_calls_itself_is_not_shared
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a)), call(:use_a)),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_numbers_of_two_kinds_do_not_share
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    kinds = { arg_a: [nil, 1], arg_b: [nil, 4] }
    assert_empty SharedSlots.share!(tree, %i[arg_a arg_b], Set.new) { |name| kinds.fetch(name) }
  end

  def test_nothing_is_handed_over_in_a_program_built_in_parts
    tree = program(func(:use_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    assert_empty SharedSlots.share!(tree, %i[arg_a arg_b], Set.new, across_routines: false) { |_name| [nil, nil] }
  end

  def test_a_routine_that_runs_one_of_several_hands_over_only_what_all_set
    tree = program(func(:make_x, set(:res_a, int(1))), func(:make_y, set(:other, int(1))),
                   func(:make_b, set(:res_b, int(2))),
                   func(:run_a, call_one_of(%i[make_x make_y], which: var_ref(:pick)), set(:out_a, var_ref(:res_a))),
                   func(:run_b, call(:make_b), set(:out_b, var_ref(:res_b))),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[res_a res_b])
  end
  # The owner of x is use_x, but make_x is also run straight from the main flow: x is then set outside any run of
  # use_x, and still held when use_x reads it, after run_y's number took the same variable.
  def test_a_number_set_by_a_routine_the_main_flow_runs_outside_the_owner_is_not_shared
    tree = program(func(:make_x, set(:x, int(5))),
                   func(:use_x, set(:out_x, var_ref(:x)), call(:make_x)),
                   func(:make_y, set(:y, int(7))),
                   func(:run_y, call(:make_y), set(:out_y, var_ref(:y))),
                   call(:make_x), call(:run_y), call(:use_x), halt)

    assert_empty shared(tree, %i[x y])
  end

  # A call of one of several runs none where the number is out of range, so it sets nothing for what follows.
  def test_a_number_a_call_of_one_of_several_may_not_set_is_not_shared
    tree = program(func(:make_x1, set(:x, int(5))), func(:make_x2, set(:x, int(6))),
                   func(:use_x, call_one_of(%i[make_x1 make_x2], which: var_ref(:sel)), set(:out_x, var_ref(:x))),
                   func(:make_y, set(:y, int(7))),
                   func(:run_y, call(:make_y), set(:out_y, var_ref(:y))),
                   set(:sel, int(0)), call(:use_x), call(:run_y), set(:sel, int(9)), call(:use_x), halt)

    assert_empty shared(tree, %i[x y])
  end

  def test_a_number_a_case_may_not_set_is_not_shared
    tree = program(func(:make_x1, set(:x, int(5))), func(:make_x2, set(:x, int(6))),
                   func(:use_x, case_(:sel, 0 => :make_x1, 1 => :make_x2), set(:out_x, var_ref(:x))),
                   func(:make_y, set(:y, int(7))),
                   func(:run_y, call(:make_y), set(:out_y, var_ref(:y))),
                   set(:sel, int(0)), call(:use_x), call(:run_y), set(:sel, int(9)), call(:use_x), halt)

    assert_empty shared(tree, %i[x y])
  end
  def test_a_number_set_in_one_routine_and_read_in_another_that_neither_calls_is_not_shared
    tree = program(func(:set_a, set(:arg_a, int(1))), func(:read_a, set(:out_a, var_ref(:arg_a))),
                   func(:use_b, set(:out_b, var_ref(:arg_b))),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:set_a), call(:read_a), call(:run_b), halt)

    assert_empty shared(tree, %i[arg_a arg_b])
  end

  def test_a_number_set_before_a_loop_and_read_in_it_by_the_callee_is_shared
    tree = program(func(:use_a, repeat(var_ref(:count), :index, set(:out_a, var_ref(:arg_a)))),
                   func(:use_b, loop_(set(:out_b, var_ref(:arg_b)))),
                   func(:run_a, set(:arg_a, int(1)), call(:use_a)),
                   func(:run_b, set(:arg_b, int(2)), call(:use_b)),
                   call(:run_a), call(:run_b), halt)

    assert_equal 1, shared(tree, %i[arg_a arg_b]).size
  end

  def test_a_number_set_only_inside_a_loop_is_not_set_after_it
    tree = program(func(:make_a, repeat(var_ref(:count), :index, set(:res_a, int(1)))),
                   func(:make_b, set(:res_b, int(2))),
                   func(:run_a, call(:make_a), set(:out_a, var_ref(:res_a))),
                   func(:run_b, call(:make_b), set(:out_b, var_ref(:res_b))),
                   call(:run_a), call(:run_b), halt)

    assert_empty shared(tree, %i[res_a res_b])
  end
end
