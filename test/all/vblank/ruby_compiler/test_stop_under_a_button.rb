# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A line that stops the game under a button test (`raise "boom" if pressed(:a)`) builds, and
# plays as Ruby does while the button is up. The build looks at each such test to see whether it
# can ever be true, and a button test is no comparison of numbers.
class TestStopUnderAButton < Minitest::Test
  include RubyAnswers

  def test_a_raise_under_a_button_press_builds_and_plays
    agrees("raise if pressed(:a)", reads: %i[passes], passes: 3) do
      passes = 0
      game_loop do
        passes += 1
        raise "boom" if pressed(:a)
      end
    end
  end

  def test_a_raise_under_a_held_button_builds_and_plays
    agrees("raise if held(:b)", reads: %i[passes], passes: 3) do
      passes = 0
      game_loop do
        passes += 1
        raise "boom" if held(:b)
      end
    end
  end
end
