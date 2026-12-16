# frozen_string_literal: true

require "test_helper"
require "plain_assignment_cost_games"

# Plain assignment builds no bigger than the verb did here (PlainAssignmentCostGames).
class TestPlainAssignmentCostOnSuperNintendo < Minitest::Test
  include PlainAssignmentCostGames

  def test_plain_assignments_cost_no_more_than_the_verbs
    assert_plain_assignments_cost_no_more(:snes)
  end
end
