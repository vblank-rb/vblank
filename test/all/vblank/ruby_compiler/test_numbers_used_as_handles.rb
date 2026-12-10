# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A helper written for the old front end's variable handles, which asks what a handle is called.
module HandleNamer
  def self.label(number) = number.name
end

# A part that keeps a number of the game's own.
class HandleHolder
  attr_accessor :hearts

  def initialize = @hearts = 7
end

# On the compiler a game number is a plain Ruby number. A helper that still asks it for a
# handle's method stops the build with words that name the line, the number and what to write
# instead, and not with Ruby's own NoMethodError.
class TestNumbersUsedAsHandles < Minitest::Test
  include RubyAnswers

  def test_a_game_variables_number_asked_for_name_is_refused_with_its_line_and_value
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        @hearts = 4
        game_variables :hearts
        HandleNamer.label(@hearts)
        game_loop { @hearts += 1 }
      end
    end

    assert_match(/test_numbers_used_as_handles\.rb:\d+: This line calls `name` on the number 4\./, error.message)
    assert_match(/a game number is a plain Ruby number/, error.message)
    assert_match(/The method that has this line was called at test_numbers_used_as_handles\.rb:\d+\./, error.message)
    assert_match(/use the number directly/, error.message)
  end

  def test_a_number_a_part_keeps_asked_for_a_handle_method_is_refused_the_same_way
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        part = HandleHolder.new
        HandleNamer.label(part.hearts)
        game_loop { part.hearts += 1 }
      end
    end

    assert_match(/This line calls `name` on the number 7\./, error.message)
  end

  # A number no part of the game keeps is not a game number: Ruby's own error stands.
  def test_a_number_that_is_no_game_number_keeps_rubys_error
    assert_raises(NoMethodError) do
      built_program(:compiled) do
        @hearts = 4
        game_variables :hearts
        HandleNamer.label(99)
        game_loop { @hearts += 1 }
      end
    end
  end

  # An error that is not a handle's method on a number stays Ruby's, whatever the number.
  def test_another_missing_method_on_a_game_number_keeps_rubys_error
    assert_raises(NoMethodError) do
      built_program(:compiled) do
        @hearts = 4
        game_variables :hearts
        @hearts.no_such_method
        game_loop { @hearts += 1 }
      end
    end
  end
end
