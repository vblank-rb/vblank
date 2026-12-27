# frozen_string_literal: true

require "test_helper"
require "open3"

# What the tree of a game costs in objects. A build makes hundreds of thousands of nodes each time
# it reads a game, and walks them many times.
class TestNodeCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Prints the objects the block in $measured makes, in a Ruby of its own where nothing else
  # allocates.
  COUNT = <<~SCRIPT
    require "vblank"
    Build = VBlank::IR::Build
    def made
      GC.start
      GC.disable
      before = GC.stat(:total_allocated_objects)
      yield
      GC.stat(:total_allocated_objects) - before
    end
  SCRIPT

  def test_asking_a_node_that_calls_nothing_what_it_calls_makes_nothing
    made = count(<<~SCRIPT)
      nodes = Array.new(1000) { Build.set(:x, Build.int(1)) }
      puts made { nodes.each(&:callees) }
    SCRIPT

    assert_operator made, :<, 100, "a node that calls nothing makes a list to say so"
  end

  # A set of a variable to a sum is four nodes, and a build makes such a line for each line of the
  # game it reads. Each node keeps which of its operands lead on and which hold a name.
  def test_building_a_node_makes_no_list_twice_to_keep_its_operands
    made = count(<<~SCRIPT)
      line = -> { Build.set(:x, Build.binop(:+, Build.var_ref(:x), Build.int(1))) }
      line.call
      puts made { 1000.times { line.call } }
    SCRIPT

    # About 46 objects a line. With each list of operands made twice over it was 66.
    assert_operator made, :<, 55_000, "building a node makes objects to keep its operands in order"
  end

  private

  def count(script)
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT + script)

    assert_predicate status, :success?, output
    output.lines.last.to_i
  end
end
