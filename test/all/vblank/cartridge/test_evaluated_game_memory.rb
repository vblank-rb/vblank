# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a build of a plain Ruby game leaves behind. A test process builds a game for every test,
# and the compiler keeps what a build writes by a token that the block holds. A kept builder that
# reaches its own token is never let go (a WeakKeyMap does not drop an entry whose value reaches
# its key), so each build left its builder, program and parse trees in memory, megabytes a test,
# and a long run swapped the machine.
class TestEvaluatedGameMemory < Minitest::Test
  include RubyAnswers

  BUILDS = 12
  MARKER = "class TestEvaluatedGameMemory"

  # The parse trees of this file that are still alive after a garbage collection.
  private def live_trees_of_this_file
    GC.start
    ObjectSpace.each_object(Prism::ProgramNode).count { |tree| tree.location.slice.include?(MARKER) }
  end

  def test_builds_of_a_game_leave_no_parse_tree_of_its_file_alive
    BUILDS.times do
      built_program(:compiled) do
        n = 0
        func(:first) { n += 1 }
        game_loop { call :first }
      end
    end

    # The builds' own parse trees are collected; one the compiler caches by file may stay.
    assert_operator live_trees_of_this_file, :<=, 2, "each of #{BUILDS} builds left a parse tree of this file alive"
  end
end
