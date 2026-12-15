# frozen_string_literal: true

require "test_helper"
require "joined_test_cost_games"

# `a && b && c` and `a || b || c` of comparisons over list reads branch from one comparison to
# the next on the SNES, as nested `if`s do (JoinedTestCostGames).
class TestSNESJoinedTestCost < Minitest::Test
  include JoinedTestCostGames

  def test_joined_tests_cost_no_more_than_nested_ifs
    assert_joined_costs_no_more_than_nested(:snes)
  end

  def test_joined_tests_play_as_the_interpreter_does
    assert_joined_plays_as_the_interpreter(:snes)
  end
end
