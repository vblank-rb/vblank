# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A game is built again from the start for as long as a build finds something new
# (VBlank::RubyCompiler.next_build). The passes that shape the finished program run on the build
# that is kept, and what they refuse is still refused.
class TestBuildsDoneAgain < Minitest::Test
  include RubyAnswers

  def test_the_passes_over_the_finished_program_run_once_however_many_builds_there_are
    calls = calls_of(:start_compiling, :declare_save_memory) do
      screen :bitmap
      count = 0
      way = 1
      game_loop do
        count += way
        way = -1 if count > 10
        draw_rect_at count, 8, 1, 1, :white
      end
    end

    assert_operator calls[:start_compiling], :>, 1, "builds of the game"
    assert_equal 1, calls[:declare_save_memory], "builds that ran the passes"
  end

  def test_a_number_too_wide_for_its_variable_is_refused
    message = assert_raises(ArgumentError) do
      built_program(:compiled) do
        screen :bitmap
        lives = var :lives, 3, width: :byte
        count = 0
        game_loop do
          count += 1
          lives = 200 if count > 5
          draw_rect_at lives, 8, 1, 1, :white
        end
      end
    end.message

    assert_match(/:lives is kept as a byte .* but the game sets it to 200/, message)
  end

  private

  # How many times building +game+ calls each method of +names+.
  def calls_of(*names, &game)
    counted = names.to_h { |name| [name, 0] }
    trace = TracePoint.new(:call) { |point| counted[point.method_id] += 1 if counted.key?(point.method_id) }
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    counted
  end
end
