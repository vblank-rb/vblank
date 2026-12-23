# frozen_string_literal: true

require "test_helper"
require "pulled_tests"
require "named_console_runs"

# A gamepad's triggers part pulled, played as JavaScript and checked against the interpreter on
# every frame (PulledTests in test/pulled_tests.rb).
class TestJSPulled < Minitest::Test
  include PulledTests

  # The game is a PlayStation's, whichever console the run plays games as.
  private def game_player = NamedConsoleRuns::JS.new
end
