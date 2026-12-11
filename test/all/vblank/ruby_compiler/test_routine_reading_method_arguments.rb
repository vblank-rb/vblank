# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A game built inside a method of a module, whose routine reads the arguments of that method. The
# arguments are locals of the method around the game block, which the build reads as numbers or
# names the game block holds.
module RoutineReadingMethodArguments
  def self.game_for(kind, turns)
    VBlank.game("ARGS", consoles: [VBlank::Testing.console], plain_ruby: :compiled) do
      total = 0
      func(:go_round) do
        case kind
        when :twice then total += turns * 2
        when :once then total += turns
        end
      end
      game_loop { call :go_round }
    end
  end
end

class TestRoutineReadingMethodArguments < Minitest::Test
  include RubyAnswers

  def test_a_routine_reads_the_arguments_of_the_method_that_builds_the_game
    program = RoutineReadingMethodArguments.game_for(:twice, 3).checked_program(err: nil, console: VBlank::Testing.console)

    assert_equal 6 * 4, game_player.run(program, frames: 4)[:total]
  end

  def test_a_routine_reads_a_name_given_to_the_method_that_builds_the_game
    program = RoutineReadingMethodArguments.game_for(:once, 5).checked_program(err: nil, console: VBlank::Testing.console)

    assert_equal 5 * 4, game_player.run(program, frames: 4)[:total]
  end
end
