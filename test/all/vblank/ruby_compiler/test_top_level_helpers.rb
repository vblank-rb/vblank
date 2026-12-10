# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A helper a game file writes at the top of the file, outside VBlank.game and any class. Ruby
# makes it a private method on Object, so game code calls it like a method of its own.
def scaled_and_clamped(value, limit)
  scaled = (value * 3) + 1
  scaled > limit ? limit : scaled
end

# The line a helper doing what a game cannot do, a write of a global, sits on.
REFUSED_LINE = __LINE__ + 4

# A helper whose body does what a game cannot do at all (it reaches for a global).
def helper_reaching_a_global(value)
  $helper_global = value
  value
end

# A top-level helper in a game file, walked where it is called as a part's method is.
class TestTopLevelHelpers < Minitest::Test
  include RubyAnswers

  COMPILER = RubyAnswers::COMPILER

  def test_a_top_level_helper_answers_as_ruby_does
    agrees("a top-level helper", reads: %i[answer], passes: 5, on: COMPILER) do
      screen :bitmap
      step = 0
      answer = 0
      game_loop do
        step += 1
        answer = scaled_and_clamped(step, 9)
      end
    end
  end

  def test_a_top_level_helper_that_does_what_a_game_cannot_is_refused_naming_its_line
    error = assert_raises(StandardError) do
      built_program(:compiled) do
        screen :bitmap
        answer = 0
        game_loop { answer = helper_reaching_a_global(answer) }
      end
    end

    assert_includes error.message, "test_top_level_helpers.rb:#{REFUSED_LINE}:", "names the line in the helper"
  end
end
