# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `instance_exec(arguments, &name)` in code that runs as the game plays, where `name` holds a Proc
# fixed while the game is built: the Proc's body is walked in place, with the game as `self`.
class TestInstanceExecOfAProc < Minitest::Test
  include RubyAnswers

  def test_a_proc_run_in_the_loop_with_arguments
    agrees("instance_exec(step, 2, &body)", reads: %i[total], passes: 4, on: COMPILER) do
      total = 0
      body = proc { |step, by| total += step * by }
      step = 0
      game_loop do
        instance_exec(step, 2, &body)
        step += 1
      end
    end
  end

  def test_a_proc_that_takes_no_arguments
    agrees("instance_exec(&body)", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      body = proc { total += 3 }
      game_loop { instance_exec(&body) }
    end
  end

  # The Proc's `self` is the game, so a verb written without a receiver is the game's.
  def test_a_proc_that_calls_a_verb_of_the_game
    game = VBlank.game("EXEC", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      seen = var(:seen, 0)
      body = proc { |by| seen.store!(seen + by) }
      game_loop { instance_exec(2, &body) }
    end

    assert_equal 6, game_player.run(game.program, frames: 3)[:seen]
  end

  def test_a_block_written_out_stays_refused
    refused("instance_exec { ... }", /`instance_exec` cannot run on the console/) do
      total = 0
      game_loop { instance_exec { total += 1 } }
    end
  end
end
