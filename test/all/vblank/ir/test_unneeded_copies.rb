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

  # Ruby's `break` and `next` in a loop go to another line and write no variable.
  def test_a_copy_read_across_a_loop_that_leaves_its_variable_alone_and_breaks_is_left_out
    body = [set(:z, var_ref(:i)), if_(binop(:==, var_ref(:i), int(1)), next_repeat), if_(binop(:==, var_ref(:i), int(2)), break_repeat)]
    tree = program(*copied_across(repeat(int(3), :i, *body)), halt)

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x read across a repeat that leaves x alone and breaks was kept"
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

  # A list's item is read later where the caller knows the list is never read past its end, and nothing between
  # changes the list.
  def test_a_copy_of_a_list_s_item_is_left_out_where_nothing_changes_the_list
    tree = program(*item_copied(list_set(:ys, int(1), int(7))), halt)

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy was left out though nothing says the list is never read past its end"
    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new) { |list| list == :xs }, "the copy of an item was kept"
    assert_equal 5, game_player.run(tree)[:y]
  end

  def test_a_copy_of_a_list_s_item_is_kept_where_the_list_is_changed_before_its_read
    { "an item" => list_set(:xs, int(1), int(7)), "every item" => list_fill(:xs, from: int(0), count: int(3), value: int(8)),
      "a loop's items" => repeat(int(3), :i, list_set(:xs, var_ref(:i), int(9))) }.each do |name, change|
      tree = program(*item_copied(change), halt)

      refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new) { true }, name
      assert_equal 5, game_player.run(tree)[:y], name
    end
  end

  # Where nobody vouches for a list, a comparison of its item that is only asked whether it holds is
  # asked later where the read is sure to run as the set does: in a line that follows in the same
  # lines, or in the question of a test, and not in the lines a test holds, which may be skipped and
  # with them the stop a read past the end makes. A number worked out from an item is kept.
  def test_a_copy_of_a_list_s_comparison_is_left_out_where_it_is_read_surely
    asked = ->(*after) { [list_new(:xs, 4, full_of: 5), set(:y, int(0)), set(:t, binop(:<, list_get(:xs, int(1)), int(9))), *after] }
    sure = program(*asked.call(if_(binop(:!=, var_ref(:t), int(0)), set(:y, int(1)))), halt)
    in_side = program(*asked.call(if_(binop(:>, int(1), int(0)), if_(binop(:!=, var_ref(:t), int(0)), set(:y, int(1))))), halt)
    in_loop = program(*asked.call(repeat(int(2), :i, if_(binop(:!=, var_ref(:t), int(0)), set(:y, int(1))))), halt)
    number = program(*item_copied, halt)

    assert_empty VBlank::IR::UnneededCopies.drop_each!(sure, [:t], Set.new), "the copy was left out though nothing vouched for the list"
    assert_equal [:t], VBlank::IR::UnneededCopies.drop_each!(sure, [:t], Set.new, lists_read_surely: true)
    [in_side, in_loop, number].each do |tree|
      assert_empty VBlank::IR::UnneededCopies.drop_each!(tree, [:t], Set.new, lists_read_surely: true)
    end
    assert_equal 1, game_player.run(sure)[:y]
    assert_equal 1, game_player.run(in_side)[:y]
  end

  # The line that changes the list works its numbers out first.
  def test_a_copy_of_a_list_s_item_read_by_the_line_that_changes_the_list_is_left_out
    tree = program(*item_copied(list_set(:xs, int(1), binop(:+, var_ref(:t), int(1))), read: false), set(:y, list_get(:xs, int(1))), halt)

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new) { true }, "the copy of an item was kept"
    assert_equal 6, game_player.run(tree)[:y]
  end

  # A loop sets its index before it asks its stop test, so a test that reads an item by the index's number reads it after.
  def test_a_copy_of_a_list_s_item_read_by_the_stop_test_of_a_loop_counting_in_its_place_is_kept
    tree = program(list_new(:xs, 4, full_of: 0), list_set(:xs, int(1), int(9)), set(:b, int(1)),
                   set(:t, list_get(:xs, binop(:&, var_ref(:b), int(3)))),
                   repeat(int(3), :b, stop_when: binop(:>, var_ref(:t), int(2))), set(:y, var_ref(:b)), halt)
    played = game_player.run(tree)[:y]

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new) { true }
    assert_equal played, game_player.run(tree)[:y]
  end

  # What costs more than a variable's read is worked out where its copy is read once, and not in a loop.
  def test_a_copy_worked_out_once_is_kept_where_it_is_read_again
    twice = program(*item_copied(set(:z, var_ref(:t))), halt)
    in_loop = program(*item_copied(repeat(int(3), :i, if_(binop(:>, var_ref(:i), int(0)), set(:y, var_ref(:t)))), read: false), halt)
    in_test = program(*item_copied(if_(binop(:>, int(1), int(0)), set(:y, var_ref(:t))), read: false), halt)

    [twice, in_loop].each { |tree| refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new, worked_out_once: true) { true } }
    assert VBlank::IR::UnneededCopies.drop!(in_test, :t, Set.new, worked_out_once: true) { true }
    [twice, in_loop, in_test].each { |tree| assert_equal 5, game_player.run(tree)[:y] }
  end

  # A test works its question out before either side runs, so a copy read in the question alone is not needed, whatever
  # the sides do. A side that changes what it copied and then reads it keeps it.
  def test_a_copy_read_by_a_test_whose_sides_change_what_it_copied
    asked = program(set(:x, int(5)), set(:t, var_ref(:x)), if_(binop(:==, var_ref(:t), int(5)), set(:x, int(9)), set(:y, int(1))), halt)
    read_in_side = program(set(:x, int(5)), set(:t, var_ref(:x)),
                           if_(binop(:==, var_ref(:t), int(5)), set(:x, int(9)), set(:y, var_ref(:t))), halt)

    assert VBlank::IR::UnneededCopies.drop!(asked, :t, Set.new), "the copy read by the test alone was kept"
    refute VBlank::IR::UnneededCopies.drop!(read_in_side, :t, Set.new), "the copy read after a side changes x was left out"
    assert_equal [1, 5], [game_player.run(asked)[:y], game_player.run(read_in_side)[:y]]
  end

  # Each side's lines run in turn, so a copy read on a side before the side changes what it copied is not needed. Read
  # after the side's change, or after the test, it is.
  def test_a_copy_read_on_a_side_of_a_test
    first_on_sides = program(set(:x, int(5)), set(:t, var_ref(:x)),
                             if_(binop(:==, var_ref(:x), int(5)), set(:y, var_ref(:t)), set(:x, int(9)))
                               .tap { |test| test.else = else_(set(:y, binop(:+, var_ref(:t), int(1))), set(:x, int(8))) },
                             halt)
    after_change = program(set(:x, int(5)), set(:t, var_ref(:x)), if_(binop(:==, var_ref(:x), int(5)), set(:x, int(9)), set(:y, var_ref(:t))), halt)
    after_test = program(set(:x, int(5)), set(:t, var_ref(:x)), if_(binop(:==, var_ref(:x), int(5)), set(:y, var_ref(:t)), set(:x, int(9))),
                         set(:z, var_ref(:t)), halt)

    assert VBlank::IR::UnneededCopies.drop!(first_on_sides, :t, Set.new), "the copy read first on each side was kept"
    refute VBlank::IR::UnneededCopies.drop!(after_change, :t, Set.new), "the copy read after a side changes x was left out"
    refute VBlank::IR::UnneededCopies.drop!(after_test, :t, Set.new), "the copy read after a test that changes x was left out"
    assert_equal [5, 5, 5], [game_player.run(first_on_sides)[:y], game_player.run(after_change)[:y], game_player.run(after_test)[:z]]
  end

  # A test with nothing on its first side still has its other side: a change there, before the
  # read, keeps the copy.
  def test_a_copy_read_after_a_change_on_the_side_a_test_takes_when_it_fails_is_kept
    failing = if_(binop(:==, var_ref(:x), int(0))).tap { |test| test.else = else_(set(:x, int(9)), set(:y, var_ref(:t))) }
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), failing, halt)

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy read after the other side changes x was left out"
    assert_equal 5, game_player.run(tree)[:y]
  end

  # An item put at the end of a list changes no variable, and only that list: a copy read across one is not needed,
  # unless it copied an item or the length of that list.
  def test_a_copy_read_across_an_item_put_at_the_end_of_a_list
    across = program(list_new(:ys, 4), *copied_across(list_push(:ys, int(3))), halt)
    of_the_list = program(list_new(:ys, 4), set(:t, list_len(:ys)), list_push(:ys, int(3)), set(:y, var_ref(:t)), halt)

    assert VBlank::IR::UnneededCopies.drop!(across, :t, Set.new), "the copy of x read across a push to ys was kept"
    refute VBlank::IR::UnneededCopies.drop!(of_the_list, :t, Set.new) { true }, "the copy of ys's length was left out across a push to ys"
    assert_equal [5, 0], [game_player.run(across)[:y], game_player.run(of_the_list)[:y]]
  end

  # A cell of a background is part of the picture, which no working-out reads.
  def test_a_copy_read_across_a_changed_cell_is_left_out
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), set_tile(:sea, int(1), int(2), 0), set(:y, var_ref(:t)), halt)

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x read across a set_tile was kept"
  end

  # A copy left out first puts its working-out in its reads' place, and that reads another copy: the
  # other is then read where each of those reads was, and is left out from all of them.
  def test_a_copy_read_by_a_copy_left_out_before_it_is_left_out_from_every_read
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), set(:u, var_ref(:t)), set(:y, var_ref(:u)), set(:z, var_ref(:u)), halt)

    assert_equal %i[u t], VBlank::IR::UnneededCopies.drop_each!(tree, %i[u t], Set.new)
    played = game_player.run(tree)
    assert_equal [5, 5], [played[:y], played[:z]]
  end

  # Raw instructions in a timer's handler can change anything, so no copy is left out.
  def test_no_copy_is_left_out_where_raw_instructions_run_outside_the_main_flow
    refute VBlank::IR::UnneededCopies.drop!(program(*copied_across, halt), :t, nil)
  end

  # A number given a variable that a later line gives another before anything reads it is left out.
  def test_a_set_given_another_number_before_its_read_is_left_out
    tree = program(list_new(:xs, 4, full_of: 0), set(:x, int(5)), set(:v, int(2)), list_set(:xs, int(1), int(7)),
                   set(:v, var_ref(:x)), set(:y, var_ref(:v)), halt)

    assert_equal 1, VBlank::IR::UnneededCopies.drop_overwritten!(tree, [:v]), "v = 2, given x before its read, was kept"
    assert_equal 5, game_player.run(tree)[:y]
  end

  def test_a_set_read_before_it_is_given_another_number_is_kept
    tree = program(set(:v, int(2)), if_(binop(:==, var_ref(:v), int(2)), set(:z, int(1))), set(:v, int(3)), set(:y, var_ref(:v)), halt)

    assert_equal 0, VBlank::IR::UnneededCopies.drop_overwritten!(tree, [:v]), "v = 2, read by a test, was left out"
    assert_equal 1, game_player.run(tree)[:z]
  end

  # The later set reads the variable, so it reads the first set's number.
  def test_a_set_read_by_the_set_that_gives_it_another_number_is_kept
    tree = program(set(:v, int(2)), set(:v, binop(:+, var_ref(:v), int(3))), set(:y, var_ref(:v)), halt)

    assert_equal 0, VBlank::IR::UnneededCopies.drop_overwritten!(tree, [:v]), "v = 2, read by v = v + 3, was left out"
    assert_equal 5, game_player.run(tree)[:y]
  end

  # A copy of a test, asked whether it holds, becomes the test itself, with the same answer either way.
  def test_a_copy_of_a_test_asked_whether_it_holds_becomes_the_test
    [3, 4].each do |x|
      tree = program(set(:x, int(x)), set(:t, binop(:>, var_ref(:x), int(3))), if_(binop(:!=, var_ref(:t), int(0)), set(:y, int(1))), halt)

      assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x > 3 was kept"
      test = tree.walk.find { |node| node.kind == :if }.cond
      assert_equal [:>, :x], [test.op, test.lhs.name], "the read did not become x > 3"
      assert_equal(x > 3 ? 1 : 0, game_player.run(tree)[:y].to_i)
    end
  end

  # A routine called between may read the variable, and a loop may run the later set no times.
  def test_a_set_across_a_call_or_a_loop_is_kept
    called = program(set(:v, int(2)), call(:peek), set(:v, int(3)), halt, func(:peek, set(:y, var_ref(:v))))
    looped = program(set(:v, int(2)), repeat(int(0), :i, set(:v, int(3))), set(:y, var_ref(:v)), halt)

    assert_equal 0, VBlank::IR::UnneededCopies.drop_overwritten!(called, [:v]), "v = 2 across a call was left out"
    assert_equal 2, game_player.run(called)[:y]
    assert_equal 0, VBlank::IR::UnneededCopies.drop_overwritten!(looped, [:v]), "v = 2 before a loop that sets v was left out"
    assert_equal 2, game_player.run(looped)[:y]
  end

  # Where a `break` or a `next` can leave before the later set, that set does not run on the way
  # out, and the first set's number is what the lines after the jump read.
  def test_a_set_a_jump_can_leave_before_it_is_given_another_number_is_kept
    [break_repeat, next_repeat].each do |jump|
      tree = program(repeat(int(2), :i, set(:v, int(2)), if_(binop(:==, var_ref(:i), int(1)), jump), set(:v, int(3))),
                     set(:y, var_ref(:v)), halt)

      assert_equal 0, VBlank::IR::UnneededCopies.drop_overwritten!(tree, [:v]), "v = 2, left by #{jump.kind}, was left out"
      assert_equal 2, game_player.run(tree)[:y]
    end
  end

  # A jump of a loop between the two sets goes round inside that loop, and the later set still runs.
  def test_a_set_past_a_loop_with_a_jump_of_its_own_is_left_out
    tree = program(set(:v, int(2)), repeat(int(2), :i, break_repeat), set(:v, int(3)), set(:y, var_ref(:v)), halt)

    assert_equal 1, VBlank::IR::UnneededCopies.drop_overwritten!(tree, [:v]), "v = 2, given 3 past a loop, was kept"
    assert_equal 3, game_player.run(tree)[:y]
  end

  # A copy handed to a routine that one line calls is read there, after the line, before anything changes what it
  # copied: the routine's lines are the lines that follow, so the copy is not needed.
  def test_a_copy_read_in_the_one_routine_that_one_line_calls_is_left_out
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), call(:use), halt, func(:use, set(:y, add_expression(:t))))

    assert VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x read in the one routine that is called once was kept"
    assert_equal 6, game_player.run(tree)[:y]
  end

  def test_a_copy_read_in_a_routine_called_from_two_lines_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), call(:use), set(:x, int(9)), call(:use), halt,
                   func(:use, set(:y, add_expression(:t))))

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though its routine is called twice"
    assert_equal 6, game_player.run(tree)[:y]
  end

  def test_a_copy_read_in_a_routine_that_writes_its_variable_before_the_read_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), call(:use), halt,
                   func(:use, set(:x, int(9)), set(:y, add_expression(:t))))

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though its routine writes x first"
    assert_equal 6, game_player.run(tree)[:y]
  end

  def test_a_copy_read_in_a_routine_after_a_line_that_writes_its_variable_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), set(:x, int(9)), call(:use), halt, func(:use, set(:y, add_expression(:t))))

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set.new), "the copy of x was left out though x is written before the call"
    assert_equal 6, game_player.run(tree)[:y]
  end

  def test_a_copy_read_in_a_routine_a_handler_reaches_is_kept
    tree = program(set(:x, int(5)), set(:t, var_ref(:x)), call(:use), halt, func(:use, set(:y, add_expression(:t))))

    refute VBlank::IR::UnneededCopies.drop!(tree, :t, Set[:t]), "the copy was left out though a handler's routines name it"
  end

  private

  def add_expression(name) = binop(:+, var_ref(name), int(1))

  # An item of xs, 5, copied into t, then +after+ (statements), and t read into y where +read+.
  def item_copied(*after, read: true)
    [list_new(:xs, 4, full_of: 5), list_new(:ys, 4, full_of: 0), set(:y, int(0)), set(:t, list_get(:xs, int(1))), *after,
     *(set(:y, var_ref(:t)) if read)]
  end

  # x set to 5 and copied into t, a list item written, then +after+ (statements), then t read into y.
  def copied_across(*after)
    [list_new(:xs, 4, full_of: 0), set(:x, int(5)), set(:t, var_ref(:x)), list_set(:xs, int(1), int(7)), *after,
     set(:y, var_ref(:t))]
  end
end
