# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `call :"level#{level}"` where `level` is a number the game works out: Ruby makes the Symbol as the
# game plays, so the call is one of the routines whose names that Symbol can be.
class TestCallByMadeName < Minitest::Test
  include RubyAnswers

  def test_a_routine_named_by_a_game_number
    agrees("call :\"level\#{level}\"", reads: %i[level total], passes: 6) do
      level = 0
      total = 0
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        level = level % 2 + 1
        call :"level#{level}"
      end
    end
  end

  def test_a_number_that_names_no_routine_stops_the_game
    stops("call :\"level\#{level}\" with no level3", /names no routine/, passes: 6) do
      level = 0
      total = 0
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        level += 1
        call :"level#{level}"
      end
    end
  end
end
