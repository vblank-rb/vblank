# frozen_string_literal: true

require "test_helper"

# What a copy's life looks like (IR::Liveness): never named, set and last read in one routine with no
# call or wait between, held across a call or a wait inside one routine, or named by more than one
# routine. A lowering reads this to decide where a copy can live: nowhere, a register, a slot shared
# with others, or a slot of its own.
class TestLiveness < Minitest::Test
  include VBlank::IR::Build

  Liveness = VBlank::IR::Liveness

  private def reading_of(tree, name) = Liveness.of(tree, [name], Set.new).fetch(name)

  def test_a_copy_set_and_read_with_nothing_between_is_for_one_stretch_of_a_routine
    tree = program(func(:work, set(:t, int(5)), set(:y, var_ref(:t))), call(:work), halt)

    assert_equal :between_lines, reading_of(tree, :t).life
  end

  def test_a_copy_held_across_a_call_is_across_a_call
    tree = program(func(:other, set(:z, int(1))),
                   func(:work, set(:t, int(5)), call(:other), set(:y, var_ref(:t))), call(:work), halt)

    assert_equal :across_call, reading_of(tree, :t).life
  end

  def test_a_copy_held_across_a_wait_is_across_a_wait
    tree = program(func(:work, set(:t, int(5)), wait_vblank, set(:y, var_ref(:t))), call(:work), halt)

    assert_equal :across_wait, reading_of(tree, :t).life
  end

  def test_a_copy_set_in_a_caller_and_read_in_a_callee_is_across_routines
    tree = program(func(:callee, set(:y, var_ref(:t))),
                   func(:caller, set(:t, int(5)), call(:callee)), call(:caller), halt)

    reading = reading_of(tree, :t)
    assert_equal :across_routines, reading.life
    assert_equal %i[callee caller], reading.routines.sort
  end

  def test_a_name_no_line_names_is_never_named
    tree = program(set(:y, int(1)), halt)

    assert_equal :never_named, reading_of(tree, :t).life
  end

  def test_a_copy_read_before_it_is_set_is_not_plain
    tree = program(func(:work, set(:y, var_ref(:t)), set(:t, int(5))), call(:work), halt)

    assert_equal :not_plain, reading_of(tree, :t).life
  end

  def test_a_name_a_handler_names_is_not_plain
    tree = program(func(:work, set(:t, int(5)), set(:y, var_ref(:t))), call(:work), halt)

    assert_equal :not_plain, Liveness.of(tree, [:t], Set[:t]).fetch(:t).life
  end

  def test_the_routines_a_routine_can_run_inside_are_those_it_calls_however_deep
    tree = program(func(:leaf, set(:z, int(1))), func(:mid, call(:leaf)), func(:top, call(:mid)), call(:top), halt)

    assert_equal %i[leaf mid], Liveness.calls_inside(tree, :top).sort
    assert_empty Liveness.calls_inside(tree, :leaf)
  end
end
