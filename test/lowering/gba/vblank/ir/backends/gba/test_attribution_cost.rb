# frozen_string_literal: true

require "test_helper"
require "open3"

# What counting the bytes of each node costs a build, in objects and never seconds. Every node of a
# game is counted in every lowering, and a build lowers the program several times to measure it, so
# an object more for a node is millions more for a big game.
class TestAttributionCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Objects made by measuring 1,000 statements, each with a node inside it, and each at two places,
  # in a Ruby of its own where nothing else allocates.
  COUNT_OBJECTS_MADE = <<~SCRIPT
    require "vblank"
    require "vblank/ir/backends/gba"
    Code = Struct.new(:pos, :branches)
    Statement = Struct.new(:kind, :name, :source)
    code = Code.new(0, 0)
    counts = VBlank::IR::Backends::GBA::Attribution.new(code)
    inner = Statement.new(:nop, nil, nil)
    nodes = Array.new(1000) { Statement.new(:nop, nil, nil) }
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    2.times { nodes.each { |node| counts.measure_statement(node) { counts.measure_node(inner) { code.pos += 4 } } } }
    puts GC.stat(:total_allocated_objects) - before
    puts counts.emitted[inner].times
  SCRIPT

  def test_measuring_a_node_makes_only_what_is_kept_of_it
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_OBJECTS_MADE)

    assert_predicate status, :success?, output
    made, places = output.lines.last(2).map(&:to_i)
    # What is kept of the 2,000 statements measured is about 16,000 objects: a count for each node
    # and the bytes of each statement. Adding to either through `with` makes 4,000 objects more.
    assert_operator made, :<, 18_000, "measuring a node makes objects it throws away"
    assert_equal 2000, places, "each place a node was lowered is still counted"
  end
end
