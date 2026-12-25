# frozen_string_literal: true

require "test_helper"
require "timeout"

# IR::CopiedRoutines on hand-built programs: two routines alike but for a number and the variable
# each holds it in, where that variable's number goes into the routine or comes out of it.
class TestCopiedRoutinesIR < Minitest::Test
  include VBlank::IR::Build

  # Long enough that making one of two routines takes out more than it puts in.
  LINES = 40

  # Each routine reads what it left in its variable the time before, on the passes that set none.
  def test_a_number_a_routine_keeps_for_its_next_call_is_carried_in_and_out
    build = lambda do
      routine = lambda do |name, number, held|
        func(name,
             if_(binop(:==, var_ref(:turn), int(0)), set(held, int(number))),
             add(:total, var_ref(held)),
             *filler(number),
             add(held, int(1)))
      end
      program(set(:turn, int(0)), set(:total, int(0)), set(:__kept_1, int(0)), set(:__kept_2, int(0)),
              routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
              loop_(long_loop, call(:first), call(:second), add(:turn, int(1)), wait_vblank))
    end

    assert_merged_plays_alike(build, reads: %i[total])
  end

  # Each routine's variable is read by its caller after the call.
  def test_a_number_the_caller_reads_after_the_call_is_carried_out
    build = lambda do
      routine = lambda do |name, number, held|
        func(name, set(held, binop(:+, var_ref(:total), int(number))), *filler(number))
      end
      program(set(:total, int(0)), set(:other, int(0)),
              routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
              loop_(long_loop, call(:first), call(:second),
                    add(:other, var_ref(:__kept_1)), add(:other, var_ref(:__kept_2)),
                    wait_vblank))
    end

    assert_merged_plays_alike(build, reads: %i[total other])
  end

  # The compiler can hold one read of a variable in two places of a program: in the routine that
  # answers in it, and in the line that uses the answer.
  def test_a_read_a_routine_shares_with_its_caller_still_reads_the_callers_variable
    build = lambda do
      answer = var_ref(:__kept_1)
      routine = lambda do |name, number, held, read|
        func(name, set(held, binop(:+, var_ref(:total), int(number))), *filler(number), add(:total, read))
      end
      program(set(:total, int(0)), set(:other, int(0)),
              routine.call(:first, 3, :__kept_1, answer), routine.call(:second, 50, :__kept_2, var_ref(:__kept_2)),
              loop_(long_loop, call(:first), call(:second), add(:other, answer), wait_vblank))
    end

    assert_merged_plays_alike(build, reads: %i[total other])
  end

  def test_routines_whose_variables_are_held_two_ways_stay_two
    routine = lambda do |name, number, held|
      func(name, set(held, binop(:+, var_ref(:total), int(number))), *filler(number), add(:total, var_ref(held)))
    end
    program = program(set(:total, int(0)), routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
                      loop_(long_loop, call(:first), call(:second), wait_vblank))

    merge(program, held_as: ->(name) { name == :__kept_1 ? 8 : nil })

    assert_equal 2, program.children.count { |node| node.kind == :func }
  end

  # A `case` of many `when`s is an `if` in the `else` of the one before, and so on down. Compared
  # by reading each `else` twice, forty of them would take a trillion reads.
  def test_routines_with_a_long_chain_of_elses_are_compared_line_by_line
    chain = lambda do |left, number|
      return add(:total, int(number)) if left.zero?

      if_(binop(:==, var_ref(:total), int(1000 + left)), add(:total, int(2))).tap { |line| line.else = else_(chain.call(left - 1, number)) }
    end
    build = lambda do
      program(set(:total, int(0)), func(:first, chain.call(40, 3)), func(:second, chain.call(40, 50)),
              loop_(long_loop, call(:first), call(:second), wait_vblank))
    end

    Timeout.timeout(10) { assert_merged_plays_alike(build, reads: %i[total]) }
  end

  # +second+ is run again from inside itself, through +middle+, and +first+ is alike with it.
  def test_a_routine_that_comes_back_to_itself_through_another_is_left_as_it_is
    routine = lambda do |name, number|
      func(name, *filler(number), if_(binop(:==, var_ref(:turn), int(0)), call(:middle)))
    end
    program = program(set(:turn, int(0)), set(:total, int(0)), routine.call(:first, 3), routine.call(:second, 50),
                      func(:middle, add(:turn, int(1)), call(:second)),
                      loop_(long_loop, set(:turn, int(0)), call(:first), wait_vblank))

    merge(program)

    assert_equal 3, program.children.count { |node| node.kind == :func }
  end

  # +inner+ calls +outer+ back, and reads after it a number that +first+ sets. What is read after
  # the calls of +outer+ is not all known until the lines of +inner+ are.
  def test_a_number_read_after_a_call_back_into_a_cycle_of_calls_is_carried_out
    build = lambda do
      routine = lambda do |name, number, held|
        func(name, set(held, binop(:+, var_ref(:total), int(number))), *filler(number))
      end
      program(set(:total, int(0)), set(:other, int(0)), set(:deep, int(0)), set(:__kept_1, int(0)), set(:__kept_2, int(0)),
              routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
              func(:outer, if_(binop(:==, var_ref(:deep), int(0)), set(:deep, int(1)), call(:inner), set(:deep, int(0))),
                   call(:first)),
              func(:inner, call(:outer), add(:other, var_ref(:__kept_1))),
              loop_(long_loop, set(:__kept_1, int(0)), call(:outer), call(:second), wait_vblank))
    end
    unmerged = build.call
    merged = build.call

    merge(merged)

    assert_equal %i[first outer inner], routine_names(merged)
    before = Reference.new.run(unmerged, frames: 4)
    after = Reference.new.run(merged, frames: 4)
    assert_equal before[:other], after[:other]
  end

  # The pair takes as many lines out of either program. They are a third of the small one, and too
  # little of the other to be worth what they add to its pass.
  def test_what_a_merge_takes_out_is_weighed_as_a_share_of_the_program
    pair_beside = lambda do |*others|
      program(set(:total, int(0)), *others, func(:first, *filler(3)), func(:second, *filler(4)),
              loop_(repeat(int(300), :i, *filler(1, 20)), call(:first), call(:second), wait_vblank))
    end
    small = pair_beside.call
    large = pair_beside.call(func(:other, *filler(5, 4000)))

    [small, large].each { |game| merge(game) }

    assert_equal %i[first], routine_names(small)
    assert_equal %i[other first second], routine_names(large)
  end

  # A counted loop sets its number at the top of each round, before any line reads it.
  def test_the_number_a_loop_counts_with_is_not_carried_round_a_call
    routine = lambda do |name, number, held|
      func(name, repeat(int(4), held, add(:total, var_ref(held))), *filler(number))
    end
    program = program(set(:total, int(0)), routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
                      loop_(repeat(int(5), :i, call(:first), call(:second)), long_loop, wait_vblank))

    merge(program)

    assert_equal %i[first], routine_names(program)
    assert_equal [:int], program.walk.select { |node| node.kind == :set && node.var.start_with?("__handed_") }.map { |node| node.value.kind }.uniq
  end

  # A loop of no rounds never sets it, so what is read after the loop is the number from before.
  def test_the_number_of_a_loop_that_may_run_no_rounds_is_carried_round_a_call
    build = lambda do
      routine = lambda do |name, number, held|
        func(name, repeat(var_ref(:turn), held, add(:total, int(1))), add(:total, var_ref(held)), *filler(number))
      end
      program(set(:turn, int(0)), set(:total, int(0)), set(:__kept_1, int(5)), set(:__kept_2, int(70)),
              routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
              loop_(long_loop, call(:first), call(:second), set(:turn, binop(:^, var_ref(:turn), int(1))), wait_vblank))
    end

    assert_merged_plays_alike(build, reads: %i[total])
  end

  # A loop that catches up with the clock goes round once on most passes, and a build cannot tell it
  # from a loop that goes round often. So the work in it is no reason to call the pass a long one.
  def test_a_loop_of_unknown_rounds_does_not_make_room_for_a_merge
    beside_a_loop_of = lambda do |rounds|
      program(set(:total, int(0)), func(:other, *filler(5, 400)),
              func(:first, add(:total, int(3)), *filler(1)), func(:second, add(:total, int(4)), *filler(1)),
              loop_(set(:late, var_ref(:total)), repeat(rounds, :i, *filler(1, 100)), call(:first), call(:second), wait_vblank))
    end
    known = beside_a_loop_of.call(int(8))
    unknown = beside_a_loop_of.call(var_ref(:late))

    [known, unknown].each { |game| merge(game) }

    assert_equal %i[other first], routine_names(known)
    assert_equal %i[other first second], routine_names(unknown)
  end

  # One that goes round a hundred times is most of the pass, so a number read in it is read nearly
  # everywhere in the pass, however long the rest is.
  def test_a_number_read_in_a_loop_of_unknown_rounds_is_weighed_as_most_of_the_pass
    beside_a_loop_of = lambda do |rounds|
      routine = ->(name, number) { func(name, repeat(rounds, :i, add(:total, int(number))), *filler(1, 200)) }
      program(set(:total, int(0)), set(:rounds, int(100)), routine.call(:first, 3), routine.call(:second, 4),
              loop_(call(:first), call(:second), wait_vblank))
    end
    known = beside_a_loop_of.call(int(8))
    unknown = beside_a_loop_of.call(var_ref(:rounds))

    [known, unknown].each { |game| merge(game) }

    assert_equal %i[first], routine_names(known)
    assert_equal %i[first second], routine_names(unknown)
  end

  # Forty copies are too big together for the Advance's quick memory, and are made one if a pass
  # runs them all. Where a pass runs those of one state, its two do fit, and a list read at a
  # variable is slow beside the rest of what is there.
  def test_the_copies_of_states_a_pass_does_not_run_are_no_reason_for_a_merge
    names = Array.new(40) { |i| :"copy_#{i}" }
    routines = lambda do
      names.each_with_index.map { |name, i| func(name, repeat(int(20), :i, add(:total, list_get(:cells, int(i)))), *filler(1, 100)) }
    end
    game = ->(*pass) { program(set(:total, int(0)), set(:state, int(0)), list_new(:cells, 40, full_of: 1), *routines.call, loop_(*pass, wait_vblank)) }
    all_run = game.call(*names.map { |name| call(name) })
    one_state_runs = game.call(names.each_slice(2).with_index.map { |two, state| [state, two.map { |name| call(name) }] }.reverse
                                    .reduce(nil) { |rest, (state, calls)| state_of(state, calls, rest) })

    [all_run, one_state_runs].each { |each| merge(each, origins: names.to_h { |name| [name, :method] }) }

    assert_equal 1, routine_names(all_run).size
    assert_equal 40, routine_names(one_state_runs).size
  end

  private

  # `if state == number`, with +lines+ under it and +rest+ after it as its `elsif`.
  def state_of(number, lines, rest)
    test = if_(binop(:==, var_ref(:state), int(number)), *lines)
    test.else = else_(rest) if rest
    test
  end

  def routine_names(program) = program.children.select { |node| node.kind == :func }.map(&:name)

  def merge(program, held_as: ->(_) {}, origins: { first: :method, second: :method })
    VBlank::IR::CopiedRoutines.merge!(program, origins, %i[__kept_1 __kept_2],
                                      kept: [], kept_as: held_as) { |_name, _like| }
  end

  # A loop that makes the two calls a small part of what the pass is estimated to do. No pass
  # runs it.
  def long_loop(rounds = 60_000)
    if_(binop(:==, var_ref(:total), int(-1)), repeat(int(rounds), :__round, add(:total, int(1))))
  end

  # Lines that add the routine's own number again and again, so that where a variable stands for
  # it, each line takes it.
  def filler(number, lines = LINES) = Array.new(lines) { add(:total, int(number)) }

  def assert_merged_plays_alike(build, reads:)
    unmerged = build.call
    merged = build.call

    merge(merged)

    assert_equal 1, merged.children.count { |node| node.kind == :func }, "the two are one routine"
    before = Reference.new.run(unmerged, frames: 4)
    after = Reference.new.run(merged, frames: 4)
    reads.each { |name| assert_equal before[name], after[name], name.to_s }
  end
end
