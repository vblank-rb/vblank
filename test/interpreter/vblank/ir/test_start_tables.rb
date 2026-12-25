# frozen_string_literal: true

require "test_helper"

# The numbers a list starts with, moved into a table (IR::StartTables), leave every list holding
# what its statements left it: a number given after anything that reads or writes a list stays
# after it.
class TestStartTables < Minitest::Test
  include VBlank::IR::Build

  # Numbers enough that a table is made of them.
  private def pushes(from) = (from...(from + 12)).map { |number| list_push(:kept, number) }

  # The copies in the folded program, once it has played to the same list and the same +variables+.
  private def assert_folds_to_the_same_list(variables: [], &statements)
    plain = program(*statements.call)
    folded = program(*statements.call)
    VBlank::IR::StartTables.new(folded).fold!
    copies = folded.walk.select { |node| node.kind == :list_copy }
    before, after = [plain, folded].map { |each| Reference.new.run(each) }

    refute_empty copies, "no table was made, so nothing is checked"
    assert_equal before.list(:kept), after.list(:kept)
    variables.each { |name| assert_equal before[name], after[name] }
    copies
  end

  # A variable given a number reads no list, so the numbers on both sides of it are one copy.
  def test_numbers_around_a_variable_given_a_number_go_in_one_table
    copies = assert_folds_to_the_same_list(variables: %i[at]) do
      [list_new(:kept, 64), *pushes(0), set(:at, 3), *pushes(20), halt]
    end

    assert_equal [24], copies.map(&:count)
  end

  # A number put in a list of width :unsigned_half is ANDed with 65535 where it is written
  # (Builder#finalize_unsigned_halves), and is as much a number written in the program.
  def test_numbers_anded_with_a_number_go_in_the_table
    masked = ->(number) { binop(:&, int(number), int(0xFFFF)) }
    copies = assert_folds_to_the_same_list do
      [list_new(:kept, 64), *(65_530...65_550).map { |number| list_push(:kept, masked.call(number)) },
       list_set(:kept, 0, masked.call(-1)), halt]
    end

    assert_equal [20], copies.map(&:count)
  end

  def test_a_variable_read_from_the_list_sees_only_the_numbers_before_it
    assert_folds_to_the_same_list(variables: %i[size]) do
      [list_new(:kept, 64), *pushes(0), set(:size, list_len(:kept)), *pushes(20), halt]
    end
  end

  def test_numbers_after_a_call_that_adds_one_stay_after_it
    assert_folds_to_the_same_list do
      [func(:add, list_push(:kept, -1)), list_new(:kept, 64), *pushes(0), call(:add), *pushes(20), halt]
    end
  end

  def test_numbers_after_a_repeat_that_adds_some_stay_after_it
    assert_folds_to_the_same_list do
      [list_new(:kept, 64), *pushes(0), repeat(3, :at, list_push(:kept, -1)), *pushes(20), halt]
    end
  end

  def test_numbers_given_to_a_list_made_again_go_to_the_new_one
    assert_folds_to_the_same_list do
      [list_new(:kept, 64), *pushes(0), list_new(:other, 4), list_push(:other, 9), list_new(:kept, 64), *pushes(20), halt]
    end
  end

  # A list made full and copied over from end to end still holds its capacity, so a build keeps
  # reading it as one whose length never changes. Copied part of the way, it does not.
  def test_a_copy_that_fills_a_full_list_does_not_resize_it
    made = list_new(:kept, 4, full_of: 0)
    resized = ->(count) { VBlank::IR::Accesses.lists_resized_once_made([made, list_copy(:kept, table: :t, at: 0, count: count)]) }

    refute_includes resized.call(4), :kept
    assert_includes resized.call(3), :kept
  end
end
