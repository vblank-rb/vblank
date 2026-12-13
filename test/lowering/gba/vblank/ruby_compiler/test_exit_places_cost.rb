# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What finding where a block may leave from costs the build (RubyCompiler::Exits). Whether a node is
# one of the lines or tests of its parent is asked of a table, not of a search through the parent's
# lines.
class TestExitPlacesCost < Minitest::Test
  include RubyAnswers

  def test_a_node_is_asked_for_among_a_blocks_lines_without_a_search_through_them
    few = identity_searches_in_exits { block_of_four_lines }
    many = identity_searches_in_exits { block_of_sixteen_lines }

    assert_equal [0, 0], [few, many], "the lines of a block were searched one by one"
  end

  private

  # The `equal?` tests made by the search through a node's places in exits.rb (the block of
  # Exits#holds?), while +build+ builds the game it returns.
  def identity_searches_in_exits(&build)
    Ractor.current[:exit_places_searches] = 0
    trace = TracePoint.new(:c_call) do |point|
      next unless point.method_id == :equal?

      where = caller_locations(1, 1).first
      Ractor.current[:exit_places_searches] += 1 if where.path.end_with?("ruby_compiler/exits.rb") && where.label.start_with?("block in") && where.label.end_with?("holds?")
    end
    trace.enable(target_thread: Thread.current, &build)
    Ractor.current[:exit_places_searches]
  end

  # A game whose loop calls a block of 4 lines.
  def block_of_four_lines
    built_program(:compiled) do
      screen :bitmap
      x = 0
      step = proc do
        x += 1
        x += 2
        x += 3
        x += 4
      end
      game_loop do
        step.call
        fill_rect x % 200, 10, 4, 4, :red
      end
    end
  end

  # The same with 16 lines.
  def block_of_sixteen_lines
    built_program(:compiled) do
      screen :bitmap
      x = 0
      step = proc do
        x += 1
        x += 2
        x += 3
        x += 4
        x += 5
        x += 6
        x += 7
        x += 8
        x += 9
        x += 10
        x += 11
        x += 12
        x += 13
        x += 14
        x += 15
        x += 16
      end
      game_loop do
        step.call
        fill_rect x % 200, 10, 4, 4, :red
      end
    end
  end
end
