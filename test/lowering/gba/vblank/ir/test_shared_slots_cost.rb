# frozen_string_literal: true

require "test_helper"

# What finding the copies that can share a variable costs the build (IR::SharedSlots). A copy is
# checked against the lines before its read for a `set` that wrote it. A line that sets another
# variable is passed over without a look at its value, so the looks grow with the copies and not
# with their square.
class TestSharedSlotsCost < Minitest::Test
  include VBlank::IR::Build

  def test_the_looks_at_a_value_grow_with_the_copies_and_not_with_their_square
    assert_equal [BASE_LOOKS * 8, BASE_LOOKS * 32], [value_looks(8), value_looks(32)]
  end

  # The decision is the same as before the table: copies that are never alive together share one
  # variable.
  def test_the_copies_still_share_one_variable
    tree, names = tree_of_copies(8)
    dropped = VBlank::IR::SharedSlots.share!(tree, names, Set.new) { |_name| [nil, nil] }

    assert_equal 7, dropped.size, "seven of eight copies give up their variable for the eighth"
  end

  # The looks for each copy: seven, counted with the build as it is. Before the lines checked for a
  # `set` of the copy skipped a `set` of another variable without a look, 8 copies took 112 looks
  # and 32 took 1,216.
  BASE_LOOKS = 7

  private

  # How many times the value of a `set` is looked at while +count+ copies, each set in both arms of
  # a test and read after it, are found to be able to share a variable.
  def value_looks(count)
    tree, names = tree_of_copies(count)
    looks = 0
    trace = TracePoint.new(:call) { |point| looks += 1 if point.method_id == :plain_set? }
    trace.enable(target_thread: Thread.current) do
      VBlank::IR::SharedSlots.share!(tree, names, Set.new) { |_name| [nil, nil] }
    end
    looks
  end

  # A loop that sets each of +count+ copies in both arms of a test and reads it after, and the
  # copies' names.
  def tree_of_copies(count)
    names = Array.new(count) { |at| :"__kept_#{at}" }
    lines = names.flat_map do |name|
      chosen = if_(binop(:<, var_ref(:x), int(5)), set(name, int(1))).tap { |branch| branch.else = else_(set(name, int(2))) }
      [chosen, set(:"out_#{name}", var_ref(name))]
    end
    [program(loop_(*lines, wait_vblank)), names]
  end
end
