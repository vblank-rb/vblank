# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "ractor_workers"

# The errors the build raises and catches for itself, such as a verb's refusal of one of the names
# a pick can be. Each keeps only the line that raised it, not the whole stack of the walk, and
# one the build has dropped is not held on to.
class TestBuildErrorsAreDropped < Minitest::Test
  runs_on_the_main_ractor! # a trace of every raise, and a count of the errors left alive
  include RubyAnswers

  def test_a_refused_name_is_kept_with_the_line_that_raised_it_alone
    refusals = []
    trace = TracePoint.new(:raise) do |point|
      refusals << point.raised_exception if point.raised_exception.message.include?("nope")
    end
    trace.enable do
      built_program(:compiled) do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          face = n > 2 ? :nope : :default
          draw_rect_at text_width("12", font: face), 8, 1, 1, :white if face != :nope
        end
      end
    end

    refute_empty refusals
    assert_operator refusals.map { |error| error.backtrace_locations.to_a.size }.max, :<=, 1
  end

  def test_an_error_nothing_else_holds_is_not_held_for_what_its_line_was_given
    answers = VBlank::RubyCompiler::NilAnswers.new
    100.times do
      answers.walking_line { raise ArgumentError, "dropped where it was caught" }
    rescue ArgumentError
      nil
    end
    GC.start

    left = ObjectSpace.each_object(ArgumentError).count { |error| error.message == "dropped where it was caught" }

    assert_operator left, :<, 10 # Ruby may still see the last few on its own stack
  end
end
