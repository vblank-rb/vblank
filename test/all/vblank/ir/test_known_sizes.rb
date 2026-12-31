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

  # The turn number of a counted loop is 0 or more inside it, so a divide that rounds down of the
  # turn number is the plain divide there, and stays as it is where the lines of the loop write it.
  def test_a_divide_of_the_turn_number_of_a_counted_loop_is_plain
    divide = rounded_down(Build.var_ref(:turn), 20)
    plain = row_after_the_pass(Build.set(:row, divide.copy), run_ranges: false)
    written = row_after_the_pass(Build.set(:turn, Build.int(-5)), Build.set(:row, divide), run_ranges: false)

    assert_equal [:/, :var_ref], [plain.op, plain.lhs.kind]
    assert_equal :-, written.lhs.op
  end

  # A sum is not followed line by line, so what is known of it is the range it stays in through the
  # whole run (NumberRanges).
  def test_a_divide_of_a_sum_of_0_or_more_is_plain
    turn = Build.var_ref(:turn)
    sum = Build.binop(:*, turn, Build.int(3))
    below = Build.binop(:-, turn, Build.int(5))
    odd_one_out = Build.binop(:-, sum, Build.binop(:%, turn, Build.int(20)))

    assert_equal :*, kept_side(rounded_down(sum, 20))
    assert_equal :-, kept_side(rounded_down(below, 20))
    assert_equal :-, kept_side(Build.binop(:/, odd_one_out, Build.int(20)))
    assert_equal :-, kept_side(Build.binop(:/, rounded_down(sum, 20).lhs, Build.int(10)))
  end

  # The loop's first line has nothing known of +count+, which a later line of the loop writes.
  def test_a_divide_of_a_variable_only_the_whole_run_shows_to_be_0_or_more_is_plain
    divide = Build.set(:row, rounded_down(Build.var_ref(:count), 20))
    counted = Build.set(:count, Build.binop(:&, Build.binop(:+, Build.var_ref(:count), Build.int(1)), Build.int(63)))

    assert_equal :var_ref, row_after_the_pass(divide.copy, after: [counted.copy]).lhs.kind
    assert_equal :-, row_after_the_pass(divide, after: [counted], run_ranges: false).lhs.op
  end

  private def rounded_down(number, divisor)
    Build.binop(:/, Build.binop(:-, number, Build.binop(:%, number.copy, Build.int(divisor))), Build.int(divisor))
  end

  # What `row` is set to once the pass has run over a counted loop of +lines+, with +after+ the
  # loop in the game's own.
  private def row_after_the_pass(*lines, after: [], run_ranges: true)
    tree = game(Build.repeat(Build.int(300), :turn, *lines), *after)
    VBlank::IR::KnownSizes.drop!(tree, VBlank::IR::UnneededCopies.names_outside_main_flow(tree),
                                 fraction_var: ->(_name) { false }, prove: ->(&proof) { proof.call }, prove_floors: ->(&proof) { proof.call },
                                 run_ranges: (-> { VBlank::IR::Backends::NumberRanges.new(tree) } if run_ranges))
    tree.walk.find { |node| node.kind == :set && node.var == :row }.value
  end

  # The operator of what is divided once the pass has run: `:-` where the remainder is still taken
  # off.
  private def kept_side(divide) = row_after_the_pass(Build.set(:row, divide)).lhs.op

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
