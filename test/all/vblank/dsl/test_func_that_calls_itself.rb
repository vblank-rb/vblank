# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `func` that calls itself, or comes round to itself through another, on every build.
class TestFuncThatCallsItself < Minitest::Test
  include RubyAnswers

  private def played(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    game_player.run(builder.program)
  end

  def test_a_func_calling_itself_twice_inside_a_repeat
    run = played do
      total = var :total, 0
      deep = var :deep, 0
      func :branch do
        total += 1
        if deep < 3
          deep += 1
          repeat(2) { call :branch }
          deep -= 1
        end
      end
      call :branch
    end

    assert_equal 15, run[:total]
    assert_equal 0, run[:deep]
  end

  def test_two_funcs_that_call_each_other
    run = played do
      left = var :left, 6
      pings = var :pings, 0
      pongs = var :pongs, 0
      func :ping do
        pings += 1
        left -= 1
        call :pong if left > 0
      end
      func :pong do
        pongs += 1
        left -= 1
        call :ping if left > 0
      end
      call :ping
    end

    assert_equal [3, 3], [run[:pings], run[:pongs]]
  end

  # The scene to run is read once as `call mode` starts: the scenes that the inner call runs are not
  # run again by the outer one.
  def test_a_scene_that_calls_what_picked_it_runs_each_scene_once
    run = played_game(3, :compiled) do
      runs = 0
      mode = :first
      func(:pick) { call mode }
      scene(:first) do
        mode = :second
        call :pick
        runs += 1
      end
      scene(:second) { runs += 16 }
      game_loop do
        mode = :first
        call :pick
      end
    end

    assert_equal 3 * 17, run[:runs]
  end

  def test_the_game_stops_when_the_calls_go_too_deep
    error = assert_raises(VBlank::IR::ProgramError) do
      played do
        steps = var :steps, 0
        func :forever do
          steps += 1
          call :forever
        end
        call :forever
      end
    end

    assert_match(/:forever called itself more than 64 calls deep/, error.message)
    assert_match(/#{File.basename(__FILE__)}:/, error.message)
  end
end
