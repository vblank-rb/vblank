# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "support/part_in_another_file"

# A refusal at a call of a method written in another file points at the line of the call, in the file that holds it.
class TestRefusalPlaces < Minitest::Test
  include RubyAnswers

  def test_a_call_with_too_many_arguments_names_the_file_of_the_call
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) { part = PartInAnotherFile.new; m = 0; game_loop { m = part.step(1, 2) } }
    end

    assert_match(/\Atest_refusal_places\.rb:\d+: /, error.message)
    refute_match(/part_in_another_file/, error.message)
  end

  # A refusal inside a method that the game's line calls names that line too, and each call on the way to it, so the
  # person who reads it can find the line of the game that reached it.
  def test_a_refusal_inside_a_called_method_names_the_line_that_called_it
    line = __LINE__ + 7
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        part = PartInAnotherFile.new
        m = 0
        game_loop do
          part.step
          m = part.reads_it_through_another_method
        end
      end
    end

    assert_match(/part_in_another_file\.rb:\d+/, error.message)
    assert_match(/Called from part_in_another_file\.rb:\d+, from test_refusal_places\.rb:#{line}/, error.message)
  end
end
