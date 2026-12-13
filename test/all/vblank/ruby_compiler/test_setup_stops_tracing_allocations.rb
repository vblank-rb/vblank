# frozen_string_literal: true

require "test_helper"
require "objspace"
require "ruby_answers"

# An object a game's setup makes on a marked line.
class SetupTracingBall
  attr_accessor :x

  def initialize = @x = 0
end

# SetupParts marks a name before its line runs and ends the mark after, and the allocation tracing
# behind it must turn off with the last mark: ObjectSpace counts its starts, so a start for each
# of two names with one stop leaves every later allocation holding its file and line.
class TestSetupStopsTracingAllocations < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  def test_a_setup_that_marks_two_names_leaves_allocation_tracing_off
    played_game(1, :compiled) do
      first = [SetupTracingBall.new].find { true }; second = [SetupTracingBall.new].find { true }
      part :play
      game_loop { first.x += second.x }
    end
    assert_nil ObjectSpace.allocation_sourcefile(Object.new)
  end

  # A setup that stops inside a marked line ends no watch.
  def test_a_setup_that_stops_after_a_marked_line_leaves_allocation_tracing_off
    assert_raises(StandardError) do
      built_program(:compiled) do
        first = [SetupTracingBall.new].find { raise "setup stops" }
        part :play
        game_loop { first.x += 1 }
      end
    end
    assert_nil ObjectSpace.allocation_sourcefile(Object.new)
  end
end
