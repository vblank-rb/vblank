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
end
