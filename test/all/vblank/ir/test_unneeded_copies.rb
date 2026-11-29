# frozen_string_literal: true

require "test_helper"

# A copy kept in a variable of its own is left out where each read can work the number out again
# and get the same answer (IR::UnneededCopies). A write to a list's item changes no variable, so a
# copy read across one is not needed; a write to the variable it copied keeps it.
class TestUnneededCopies < Minitest::Test
  include VBlank::IR::Build

  def test_a_copy_read_across_a_list_item_write_is_left_out
    tree = program(*copied_across, halt)

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x read across a list_set was kept"
    assert_equal 5, game_player.run(tree)[:y]
  end

  def test_a_copy_read_across_a_list_item_write_and_a_write_of_what_it_copied_is_kept
    tree = program(*copied_across(set(:x, int(9))), halt)

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though x is written before its read"
    assert_equal 5, game_player.run(tree)[:y]
  end

  # A `repeat` writes its own index, and its lines are proven one by one: a copy read across a loop
  # that leaves the copied variable alone is not needed, and one across a loop that writes it is.
  def test_a_copy_read_across_a_loop_that_leaves_its_variable_alone_is_left_out
    tree = program(*copied_across(repeat(int(3), :i, set(:z, var_ref(:i)))), halt)

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x read across a repeat that leaves x alone was kept"
    assert_equal 5, game_player.run(tree)[:y]
  end

  def test_a_copy_read_across_a_loop_that_writes_its_variable_is_kept
    tree = program(*copied_across(repeat(int(3), :i, add(:x, int(1)))), halt)

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though the repeat writes x"
    assert_equal 5, game_player.run(tree)[:y]
  end

  # A repeat whose index is the copied variable writes it on every round, so a copy read after the
  # loop is kept.
  def test_a_copy_read_across_a_loop_counting_in_its_variable_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), repeat(int(3), :x, set(:z, int(1))), set(:y, var_ref(:t)), halt)

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though the repeat counts in x"
    assert_equal 5, game_player.run(tree)[:y]
  end

  # A repeat sets its index before it asks its stop test, so a stop test reading the copy reads it
  # after the write, even in a loop with no lines of its own.
  def test_a_copy_read_by_the_stop_test_of_a_loop_counting_in_its_variable_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)),
                   repeat(int(3), :x, stop_when: binop(:==, var_ref(:t), int(0))), set(:y, var_ref(:x)), halt)
    played = game_player.run(tree)[:y]

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy read by the stop test was left out"
    assert_equal played, game_player.run(tree)[:y]
  end

  private

  # x set to 5 and copied into t, a list item written, then +after+ (statements), then t read into y.
  def copied_across(*after)
    [list_new(:xs, 4, full_of: 0), set(:x, int(5)), set(:t, var_ref(:x)), list_set(:xs, int(1), int(7)), *after,
     set(:y, var_ref(:t))]
  end
end
