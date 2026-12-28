# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "prism"

# What reading a game file for the calls of a verb costs the build (RubyCompiler::ReadingVerbs). A
# verb that goes on reading its arguments asks where each of its calls is written, and the answer
# comes from one pass over the file for each verb, not one pass for each call.
class TestReadingVerbsCost < Minitest::Test
  include RubyAnswers

  def test_a_game_file_is_searched_once_for_each_verb_and_not_once_for_each_call
    small = file_passes_for do
      screen :tiled
      image(:dot, "o" => :white) { "oooooooo\n" * 8 }
      sprite :dot, at: [8, 8]
      sprite :dot, at: [16, 8]
      sprite :dot, at: [24, 8]
      sprite :dot, at: [32, 8]
      sprite :dot, at: [40, 8]
      sprite :dot, at: [48, 8]
      game_loop { nil }
    end
    large = file_passes_for do
      screen :tiled
      image(:dot, "o" => :white) { "oooooooo\n" * 8 }
      sprite :dot, at: [8, 8]
      sprite :dot, at: [16, 8]
      sprite :dot, at: [24, 8]
      sprite :dot, at: [32, 8]
      sprite :dot, at: [40, 8]
      sprite :dot, at: [48, 8]
      sprite :dot, at: [56, 8]
      sprite :dot, at: [64, 8]
      sprite :dot, at: [72, 8]
      sprite :dot, at: [80, 8]
      sprite :dot, at: [88, 8]
      sprite :dot, at: [96, 8]
      sprite :dot, at: [104, 8]
      sprite :dot, at: [112, 8]
      sprite :dot, at: [120, 8]
      sprite :dot, at: [128, 8]
      sprite :dot, at: [136, 8]
      sprite :dot, at: [144, 8]
      sprite :dot, at: [152, 8]
      sprite :dot, at: [160, 8]
      sprite :dot, at: [168, 8]
      sprite :dot, at: [176, 8]
      sprite :dot, at: [184, 8]
      sprite :dot, at: [192, 8]
      game_loop { nil }
    end

    one_pass = nodes_under(Prism.parse_file(__FILE__).value)

    assert_equal one_pass, small, "six calls of a verb visited #{small} nodes, a file holds #{one_pass}"
    assert_equal small, large, "four times the calls visited #{large} nodes against #{small}"
  end

  private

  # The nodes of a game file the build of +game+ visits to find where a verb is called.
  def file_passes_for(&game)
    Ractor.current[:reading_verbs_visits] = 0
    trace = TracePoint.new(:call) { |point| Ractor.current[:reading_verbs_visits] += 1 if point.method_id == :collect_sites }
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    Ractor.current[:reading_verbs_visits]
  end

  def nodes_under(node) = 1 + node.compact_child_nodes.sum { |child| nodes_under(child) }
end
