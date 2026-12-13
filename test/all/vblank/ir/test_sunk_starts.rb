# frozen_string_literal: true

require "test_helper"

# IR::SunkStarts on trees written by hand: the start a sprite line sets again leaves the top of the
# body and goes to the ways through the next `if` that do not write the number, and stays where it
# is when moving it would change what the pass leaves.
class TestSunkStarts < Minitest::Test
  Build = VBlank::IR::Build

  private def start = Build.set(:on, Build.int(0))

  private def show = Build.set(:on, Build.int(1))

  private def body(*statements) = Build.program(*statements)

  private def sunk(tree)
    first = tree.children.first
    VBlank::IR::SunkStarts.sink!([first])
    tree
  end

  # Both sides of the test end with the number set, and the line at the top is gone.
  def test_a_start_goes_to_the_way_through_an_if_that_does_not_write_it
    tree = sunk(body(start, Build.if_(Build.binop(:>=, Build.var_ref(:passes), Build.int(18)), show)))

    assert_equal [:if], tree.children.map(&:kind)
    shown, other = tree.children.first.then { |node| [node.children, node.else.children] }
    assert_equal [1], shown.map { |node| node.value.value }
    assert_equal [0], other.map { |node| node.value.value }
  end

  # A write inside a nested test: the start goes where that test does not write.
  def test_a_start_goes_to_each_way_through_nested_tests
    inner = Build.if_(Build.binop(:==, Build.var_ref(:tick), Build.int(0)), show)
    tree = sunk(body(start, Build.if_(Build.binop(:>=, Build.var_ref(:passes), Build.int(18)), inner)))

    outer = tree.children.first
    assert_equal [0], outer.else.children.map { |node| node.value.value }
    assert_equal [0], outer.children.first.else.children.map { |node| node.value.value }
  end

  # A read of the number in the test: the start is what the test sees, so it stays.
  def test_a_start_stays_when_a_test_reads_the_number
    tree = sunk(body(start, Build.if_(Build.binop(:==, Build.var_ref(:on), Build.int(0)), show)))

    assert_equal %i[set if], tree.children.map(&:kind)
  end

  # A routine called before the first mention could read the number.
  def test_a_start_stays_when_a_routine_is_called_before_the_write
    tree = sunk(body(start, Build.call(:other), Build.if_(Build.var_ref(:passes), show)))

    assert_equal %i[set call if], tree.children.map(&:kind)
  end

  # A jump, a frame or a read of the number by name in the way leaves the start where it is.
  def test_a_start_stays_when_a_jump_a_frame_or_a_copy_is_in_the_way
    [Build.if_(Build.var_ref(:stop), Build.break_repeat), Build.next_repeat, Build.wait_vblank,
     Build.copy(:other, :on)].each do |between|
      tree = sunk(body(start, between, Build.if_(Build.var_ref(:passes), show)))

      assert_equal :set, tree.children.first.kind, "the start moved past a #{between.kind}"
    end
  end

  # A break inside the test that writes: the way out of it needs the start too, so it stays.
  def test_a_start_stays_when_the_test_that_writes_has_a_break_in_it
    tree = sunk(body(start, Build.if_(Build.var_ref(:passes), Build.break_repeat, show)))

    assert_equal %i[set if], tree.children.map(&:kind)
  end
end
