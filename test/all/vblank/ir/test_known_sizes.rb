# frozen_string_literal: true

require "test_helper"

# IR::KnownSizes on trees written by hand: what lets it leave out a checked stop, and what makes it keep one. The compiler's
# games that hold it to Ruby's answers are test/all/vblank/ruby_compiler/test_sizes_in_flow.rb's.
class TestKnownSizes < Minitest::Test
  Build = VBlank::IR::Build

  # `if the list is empty then stop`, as a line that reads an end of an Array checks.
  private def not_empty_check = Build.if_(Build.binop(:<, Build.list_len(:xs), Build.int(1)), Build.stop("empty", checked: true))

  private def stops_left(tree) = tree.walk.count { |node| node.kind == :stop }

  private def drop_checks(tree, &fraction_var)
    outside = VBlank::IR::UnneededCopies.names_outside_main_flow(tree)
    VBlank::IR::KnownSizes.drop!(tree, outside, fraction_var: fraction_var || ->(_name) { false }, prove: ->(&proof) { proof.call })
  end

  private def game(*main_flow, others: [])
    Build.program(Build.list_new(:xs, 4), *others, Build.loop_(Build.wait_vblank, *main_flow))
  end

  def test_the_second_of_two_reads_of_an_end_needs_no_check
    tree = game(not_empty_check, not_empty_check)

    assert_equal 1, drop_checks(tree)
    assert_equal 1, stops_left(tree)
  end

  def test_a_line_that_takes_an_item_between_the_reads_keeps_the_check
    tree = game(not_empty_check, Build.list_drop(:xs, from: :front), not_empty_check)

    assert_equal 0, drop_checks(tree)
    assert_equal 2, stops_left(tree)
  end

  def test_a_call_between_the_reads_keeps_the_check
    tree = game(not_empty_check, Build.call(:drain), not_empty_check, others: [Build.func(:drain, Build.list_drop(:xs, from: :back))])

    assert_equal 0, drop_checks(tree)
  end

  def test_a_list_a_timer_handler_changes_is_never_known
    handler = [Build.func(:tick, Build.list_drop(:xs, from: :front)), Build.timer_start(:t, 60), Build.on_timer(:t, Build.call(:tick))]
    tree = game(not_empty_check, not_empty_check, others: handler)

    assert_equal 0, drop_checks(tree)
    assert_equal 2, stops_left(tree)
  end

  def test_a_loop_that_takes_an_item_keeps_the_check_inside_it_and_after_it
    taking = Build.repeat(3, :i, not_empty_check, Build.list_drop(:xs, from: :front))
    tree = game(not_empty_check, taking, not_empty_check)

    assert_equal 0, drop_checks(tree), "the first turn's check is answered, the second's is not, and neither is the one after"
    assert_equal 3, stops_left(tree)
  end

  def test_a_branch_that_takes_an_item_keeps_the_check_after_it
    branch = Build.if_(Build.binop(:>, Build.var_ref(:a), Build.int(0)), Build.list_drop(:xs, from: :front))
    tree = game(not_empty_check, branch, not_empty_check)

    assert_equal 0, drop_checks(tree)
  end

  def test_the_callers_proof_decides_whether_a_check_is_left_out
    tree = game(not_empty_check, Build.list_drop(:xs, from: :front), not_empty_check)
    outside = VBlank::IR::UnneededCopies.names_outside_main_flow(tree)
    left_out = VBlank::IR::KnownSizes.drop!(tree, outside, fraction_var: ->(_name) { false }, prove: ->(&_proof) { true })

    assert_equal 2, left_out, "the caller's proof decides: asked to leave every check out, it does"
  end

  def test_nothing_is_dropped_where_something_outside_the_main_flow_cannot_be_told
    tree = game(not_empty_check, not_empty_check)

    assert_equal 0, VBlank::IR::KnownSizes.drop!(tree, nil, fraction_var: ->(_name) { false }, prove: ->(&proof) { proof.call })
  end
end
