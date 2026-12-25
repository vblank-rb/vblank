# frozen_string_literal: true

require "test_helper"

# IR::CopiedRoutines on hand-built programs: two routines alike but for a number and the variable
# each holds it in, where that variable's number goes into the routine or comes out of it.
class TestCopiedRoutinesIR < Minitest::Test
  include VBlank::IR::Build

  # Long enough that making one of two routines takes out more than a merge must.
  LINES = 4000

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
              loop_(call(:first), call(:second), add(:turn, int(1)), wait_vblank))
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
              loop_(call(:first), call(:second),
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
              loop_(call(:first), call(:second), add(:other, answer), wait_vblank))
    end

    assert_merged_plays_alike(build, reads: %i[total other])
  end

  def test_routines_whose_variables_are_held_two_ways_stay_two
    routine = lambda do |name, number, held|
      func(name, set(held, binop(:+, var_ref(:total), int(number))), *filler(number), add(:total, var_ref(held)))
    end
    program = program(set(:total, int(0)), routine.call(:first, 3, :__kept_1), routine.call(:second, 50, :__kept_2),
                      loop_(call(:first), call(:second), wait_vblank))

    merge(program, held_as: ->(name) { name == :__kept_1 ? 8 : nil })

    assert_equal 2, program.children.count { |node| node.kind == :func }
  end

  # +second+ is run again from inside itself, through +middle+, and +first+ is alike with it.
  def test_a_routine_that_comes_back_to_itself_through_another_is_left_as_it_is
    routine = lambda do |name, number|
      func(name, *filler(number), if_(binop(:==, var_ref(:turn), int(0)), call(:middle)))
    end
    program = program(set(:turn, int(0)), set(:total, int(0)), routine.call(:first, 3), routine.call(:second, 50),
                      func(:middle, add(:turn, int(1)), call(:second)),
                      loop_(set(:turn, int(0)), call(:first), wait_vblank))

    merge(program)

    assert_equal 3, program.children.count { |node| node.kind == :func }
  end

  private

  def merge(program, held_as: ->(_) {})
    VBlank::IR::CopiedRoutines.merge!(program, { first: :method, second: :method }, %i[__kept_1 __kept_2],
                                      kept: [], kept_as: held_as) { |_name, _like| }
  end

  # Lines that add the routine's own number again and again, so that where a variable stands for
  # it, each line takes it.
  def filler(number) = Array.new(LINES) { add(:total, int(number)) }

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
