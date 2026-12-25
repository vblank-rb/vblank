# frozen_string_literal: true

require "test_helper"

# IR::PassEstimate on hand-built programs: how often a pass runs a routine, and whether work added
# to one makes some pass too much longer.
class TestPassEstimate < Minitest::Test
  include VBlank::IR::Build

  def test_a_routine_runs_as_often_as_the_loops_and_tests_around_its_call_say
    assert_equal 1, runs_a_pass(call(:step))
    assert_equal 12, runs_a_pass(repeat(int(12), :i, call(:step)))
    assert_equal 0.5, runs_a_pass(if_(binop(:>, var_ref(:x), int(3)), call(:step)))
    assert_equal 6, runs_a_pass(repeat(int(12), :i, if_(binop(:>, var_ref(:x), int(3)), call(:step))))
  end

  def test_a_loop_of_unknown_rounds_and_a_while_run_eight
    assert_equal 8, runs_a_pass(repeat(var_ref(:x), :i, call(:step)))
    assert_equal 8, runs_a_pass(repeat(int(0x7FFFFFFF), :i, call(:step), stop_when: var_ref(:x)))
  end

  def test_calls_of_calls_multiply
    row = func(:row, repeat(int(4), :i, call(:step)))

    assert_equal 20, runs_a_pass(repeat(int(5), :j, call(:row)), row)
  end

  def test_a_routine_that_comes_back_to_itself_is_counted_once
    around = func(:around, call(:step), call(:around))

    assert_equal 1, runs_a_pass(call(:around), around)
  end

  # Setup runs once, however long it is.
  def test_what_runs_before_the_game_loop_is_no_part_of_a_pass
    program = program(repeat(int(1000), :i, call(:step)), func(:step, add(:x, int(1))), loop_(add(:x, int(1))))

    assert VBlank::IR::PassEstimate.new(program).longer_by_at_most?(0, { step: 1 })
  end

  def test_work_is_weighed_against_the_pass_it_is_added_to
    # `call` is 1 node, and `add` 2, a hundred times over.
    estimate = estimate_of(call(:step), *Array.new(100) { add(:x, int(1)) })

    assert estimate.longer_by_at_most?(0.1, { step: 20 })
    refute estimate.longer_by_at_most?(0.1, { step: 21 })
  end

  def test_each_state_is_a_pass_of_its_own
    long = Array.new(100) { add(:x, int(1)) }
    one_state_or_the_other = if_(binop(:==, var_ref(:state), int(0)), *long)
    one_state_or_the_other.else = else_(if_(binop(:==, var_ref(:state), int(1)), call(:step)))
    any_pass = [if_(binop(:>, var_ref(:x), int(0)), *long), if_(binop(:>, var_ref(:x), int(1)), call(:step))]

    refute estimate_of(one_state_or_the_other).longer_by_at_most?(0.1, { step: 10 })
    assert estimate_of(*any_pass).longer_by_at_most?(0.1, { step: 10 })
  end

  # Of two states, one runs both routines and the other one of them. A pass runs no third.
  def test_the_routines_a_pass_runs_are_those_of_the_state_that_runs_most
    states = if_(binop(:==, var_ref(:state), int(0)), call(:step), call(:around))
    states.else = else_(if_(binop(:==, var_ref(:state), int(1)), call(:other)))
    estimate = estimate_of(states, routines: [func(:around, call(:row)), func(:row, add(:x, int(1))), func(:other, add(:x, int(1)))])

    assert_equal 2, estimate.most_run_per_pass(%i[step row other])
    assert_equal 1, estimate.most_run_per_pass(%i[step other])
    assert_equal 0, estimate.most_run_per_pass(%i[unused])
  end

  def test_the_routines_of_every_line_outside_a_state_run_together
    estimate = estimate_of(call(:step), if_(binop(:>, var_ref(:x), int(3)), call(:other)), call(:step),
                           routines: [func(:other, add(:x, int(1)))])

    assert_equal 2, estimate.most_run_per_pass(%i[step other])
  end

  def test_a_line_runs_as_often_as_the_loops_and_tests_around_it_say
    inner = add(:x, var_ref(:y))
    test = if_(binop(:>, var_ref(:x), int(3)), inner)
    lines = [add(:x, int(1)), repeat(int(12), :i, test)]

    runs = estimate_of(call(:step)).runs_by_node(lines)

    assert_equal [1, 12, 6, 6], [lines.first, test, inner, inner.operand_nodes.first].map { |node| runs.fetch(node) }
  end

  # A `while` asks its test at the top of every round, and its count, which is a number no game
  # reaches, once.
  def test_the_test_of_a_while_runs_every_round
    test = binop(:>, var_ref(:x), int(3))
    line = repeat(int(12), :i, add(:x, int(1)), stop_when: test)

    runs = estimate_of(call(:step)).runs_by_node([line])

    assert_equal [1, 12, 12], [line.count, test, test.lhs].map { |node| runs.fetch(node) }
    # `call` is 1 node, the loop 3 (itself, its count, its test's variable) and the variable is read
    # 12 times.
    looped = estimate_of(call(:step), repeat(int(100), :i, stop_when: var_ref(:x)))
    assert looped.longer_by_at_most?(0.1, { step: 10 })
  end

  private

  # How many times a pass of +line+ runs the routine `step`: how much longer work added to it makes
  # the pass, held against the same work in a routine that the pass runs once.
  def runs_a_pass(line, *routines)
    estimate = estimate_of(line, call(:once), routines: [func(:once, add(:x, int(1))), *routines])
    longer = %i[step once].map { |name| (0.0..100.0).bsearch { |share| estimate.longer_by_at_most?(share, { name => 1 }) } }
    longer.reduce(:/).round(6)
  end

  def estimate_of(*lines, routines: [])
    VBlank::IR::PassEstimate.new(program(func(:step, add(:x, int(1))), *routines, loop_(*lines)))
  end
end
