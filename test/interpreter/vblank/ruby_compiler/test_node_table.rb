# frozen_string_literal: true

require "test_helper"

# Every kind of node the loaded Prism can hand the compiler is decided: compiled, run as Ruby, or
# refused with the one compiler error. A newer Prism with a kind nobody decided fails here. It
# plays no game, so it runs once, on the interpreter's run.
class TestNodeTable < Minitest::Test
  NodeTable = VBlank::RubyCompiler::NodeTable

  def test_every_loaded_prism_node_class_has_a_row
    assert_empty NodeTable.classes_without_row, "Give each of these a row in RubyCompiler::NodeTable"
  end

  def test_a_node_class_with_no_row_is_named
    unknown = Class.new

    assert_equal [unknown], NodeTable.classes_without_row([Prism::IntegerNode, unknown])
  end

  def test_every_row_names_a_class_of_the_loaded_prism
    assert_empty NodeTable.names_without_class, "Each of these rows names no class of the loaded Prism"
  end

  def test_setup_runs_every_node_as_ruby
    assert(Prism::Node.subclasses.all? { |kind| NodeTable.row(kind).setup == :ruby })
  end

  def test_a_class_made_while_the_game_plays_is_refused_in_per_frame_code
    assert_equal :refused, NodeTable.row(Prism::ClassNode).per_frame
    assert_equal :refused, NodeTable.row(Prism::XStringNode).per_frame
    assert_equal :compiled, NodeTable.row(Prism::IfNode).per_frame
  end

  # The design's list of refused kinds, in docs/plain-ruby-compiler/prism-nodes.md, is the table's.
  def test_the_refused_rows_are_the_ones_the_design_lists
    page = File.read(VBlank.root.join("docs", "plain-ruby-compiler", "prism-nodes.md"))
    list = page[/^# Every Prism node is decided\n.*?these rows are\nrefused.*?\n(.*?)^Every other row/m, 1]
    listed = list.scan(/`(\w+Node)`/).flatten.map(&:to_sym)

    assert_equal NodeTable::REFUSED.keys.sort, listed.sort
  end
end
