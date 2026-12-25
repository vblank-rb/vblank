# frozen_string_literal: true

require "test_helper"
require "joined_test_cost_games"

# `a && b && c` and `a || b || c` of comparisons over list reads branch from one comparison to the
# next on the Genesis, as nested `if`s do (JoinedTestCostGames).
class TestGenesisJoinedTestCost < Minitest::Test
  include JoinedTestCostGames

  def test_joined_tests_cost_no_more_than_nested_ifs
    assert_joined_costs_no_more_than_nested(:genesis)
  end

  def test_joined_tests_play_as_the_interpreter_does
    assert_joined_plays_as_the_interpreter(:genesis)
  end

  # A join written with `&` or `|` keeps its right side: an item past the end of a list stops the
  # game even where the left side has decided, as the interpreter does.
  def test_a_dsl_join_still_stops_the_game_on_a_read_past_the_end
    games = [
      VBlank.game("STOPS AND", consoles: %i[genesis]) do
        nums = list :nums, capacity: 4, full_of: 1
        at = 6
        seen = 0
        game_loop do
          at = 6 if pressed(:a) # a write, so that at is a number the game keeps
          seen = 1 if (at < 4) & (nums[at] == 1)
        end
      end,
      VBlank.game("STOPS OR", consoles: %i[genesis]) do
        nums = list :nums, capacity: 4, full_of: 1
        at = 6
        seen = 0
        game_loop do
          at = 6 if pressed(:a) # a write, so that at is a number the game keeps
          seen = 1 if (at > 0) | (nums[at] == 1)
        end
      end
    ]
    games.each do |game|
      error = assert_raises(VBlank::IR::ProgramError) do
        VBlank::IR::Backends::Genesis::HeadlessRun.new.run(game.program(console: :genesis), frames: 3)
      end
      assert_match(/out of range/, error.message)
    end
  end
end
