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

  # Where one statement of 1,000 is asked about, how many times the start of one is read, counted
  # once the statements have been put in order for the first question.
  COUNT_SPANS_READ = <<~SCRIPT
    require "vblank"
    require "vblank/ir/backends/gba"
    Code = Struct.new(:pos, :branches)
    Statement = Struct.new(:kind, :name, :source)
    code = Code.new(0, 0)
    counts = VBlank::IR::Backends::GBA::Attribution.new(code)
    1000.times { |at| counts.measure_statement(Statement.new(:nop, nil, "game.rb:\#{at}")) { code.pos += 4 } }
    counts.statements_within(0..4)
    read = 0
    trace = TracePoint.new(:c_call) { |called| read += 1 if called.method_id == :from }
    found = trace.enable { counts.statements_within(2000..2004) }
    puts read
    puts found.size
  SCRIPT

  # A build asks for the statements of every routine, so reading each statement for each question
  # costs the routines times the statements.
  def test_a_question_reads_few_of_the_statements_outside_its_stretch
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_SPANS_READ)

    assert_predicate status, :success?, output
    read, found = output.lines.last(2).map(&:to_i)
    assert_equal 1, found
    # A search by halves reads about ten starts of 1,000, then those inside and one past them.
    assert_operator read, :<, 30, "statements outside the stretch are read"
    assert_operator read, :>, 0, "nothing was counted"
  end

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
