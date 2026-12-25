# frozen_string_literal: true

require "test_helper"
require "running_child"

# The child Ruby a test runs code in (RunningChild).
class TestRunningChild < Minitest::Test
  include RunningChild

  def test_a_child_whose_code_ruby_cannot_read_says_why
    failure = assert_raises(Minitest::Assertion) { ruby_within(60, "def nothing(\n") }

    assert_match(/syntax/i, failure.message)
  end
end
