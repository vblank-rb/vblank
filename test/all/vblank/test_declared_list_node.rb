# frozen_string_literal: true

require "test_helper"

# The builder's answer to "is this name a declared list, and where", which the compiler asks for
# every read of a list's item. It looks through the statements only, which is where a list is
# declared, and gives the answer a look through every node gives.
class TestDeclaredListNode < Minitest::Test
  def test_a_list_declared_late_and_one_never_declared_are_answered_as_a_full_walk_answers
    builder = VBlank::Builder.new
    builder.instance_eval do
      total = var(:total, 0)
      repeat(3) do
        total = (total + 1) * 2 + (total % 5)
      end
      list :late, capacity: 4
    end

    assert_same full_walk_answer(builder, :late), builder.declared_list_node(:late)
    assert_nil full_walk_answer(builder, :never_declared)
    assert_equal :late, builder.declared_list_node(:late).name
    assert_nil builder.declared_list_node(:never_declared)
  end

  def test_a_look_for_a_list_walks_no_value_nodes
    builder = VBlank::Builder.new
    builder.instance_eval do
      total = var(:total, 0)
      repeat(3) { total = (total + 1) * 2 + (total % 5) }
    end
    walked = 0
    watch = TracePoint.new(:call) { |point| walked += 1 if point.method_id == :walk_tree_afresh }
    watch.enable(target_thread: Thread.current) { builder.declared_list_node(:never_declared) }

    assert_equal 0, walked
  end

  private

  def full_walk_answer(builder, name)
    builder.program.walk.find { |node| node.kind == :list_new && node.name == name }
  end
end
