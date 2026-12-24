# frozen_string_literal: true

require "test_helper"

# Asking which list a name is (Builder#declared_list_node) is done for every list a game's test
# reads while the game is still being read, so a large game asks it many thousands of times. It
# stops at the declaration instead of reading every node of the program first.
#
# The `var` lines in this file stay: the tree is hand-built, where a plain number is not a game
# number.
class TestDeclaredListNodeCost < Minitest::Test
  # A builder whose program counts the nodes a walk of it gives out.
  class Counted
    attr_reader :builder, :visits

    def initialize(&block)
      @builder = VBlank::Builder.new
      @builder.instance_eval(&block)
      @visits = 0
      count_walks_of(@builder.program)
    end

    private def count_walks_of(program)
      counted = self
      program.define_singleton_method(:walk) do |&each_node|
        return enum_for(:walk) unless each_node

        super(&proc { |node| counted.count_visit(node, &each_node) })
      end
    end

    public def count_visit(node)
      @visits += 1
      yield node
    end
  end

  def counted_program
    Counted.new do
      list :first, capacity: 4
      list :second, capacity: 8
      total = var :total, 0
      300.times { total = total + 1 }
    end
  end

  def test_a_declared_list_is_found_without_reading_the_whole_program
    program = counted_program
    made = program.builder.declared_list_node(:first)

    assert_equal :list_new, made.kind
    assert_equal 4, made.capacity
    assert_operator program.visits, :<=, 3
  end

  def test_the_second_list_is_found_beside_the_first
    program = counted_program
    made = program.builder.declared_list_node(:second)

    assert_equal 8, made.capacity
    assert_operator program.visits, :<=, 5
  end

  def test_a_name_no_list_has_is_nothing
    assert_nil counted_program.builder.declared_list_node(:third)
  end
end
