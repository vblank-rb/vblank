# frozen_string_literal: true

require "test_helper"

# `each_pass`: a step an effect takes once a pass of the game loop, started and stopped as the
# game says. `start` takes the first step there and then, on the pass that calls it, and the
# rest one a pass after it until `stop` — which is how a game being copied steps its effects, in
# its own passes, however many frames a slow one takes.
#
# A pass told to take several frames is the interpreter's alone to be told, so that test is in
# test/interpreter/vblank/builder/test_each_pass_interpreter.rb.
class TestEachPass < Minitest::Test
  # The steps taken, read at the end of each turn of a game's loop: the first is read before turn 1,
  # so turn n's end is at n.
  private def steps_by_turn(program, frames)
    seen = []
    run = game_player
    run.each_vblank { seen << run[:steps] }
    run.run(program, frames: frames)
    seen
  end

  private def game(&block)
    VBlank.game("PASSES", consoles: [game_console], &block).program(console: game_console)
  end

  # A step that counts itself and stops after four, started on turn 3.
  private def counting_started_on(turn_to_start)
    game do
      screen :bitmap
      steps = 0
      each_pass(:counting) do |job|
        steps += 1
        job.stop if steps == 4
      end
      turn = 0
      game_loop do
        turn += 1
        each_pass(:counting).start if turn == turn_to_start
      end
    end
  end

  def test_start_takes_a_step_on_its_own_pass_and_one_a_pass_until_stop
    seen = steps_by_turn(counting_started_on(3), 10)

    assert_equal [0, 0, 0, 1, 2, 3, 4, 4, 4, 4], seen
  end

  def test_starting_a_running_step_does_nothing
    program = game do
      screen :bitmap
      steps = 0
      each_pass(:counting) do |job|
        steps += 1
        job.stop if steps == 4
      end
      turn = 0
      game_loop do
        turn += 1
        each_pass(:counting).start if turn >= 2 && turn <= 4
      end
    end

    assert_equal [0, 0, 1, 2, 3, 4], steps_by_turn(program, 6)
  end

  # A step that stops its own job and starts it again keeps running, and takes its next step on
  # the next pass rather than again at once.
  def test_a_step_that_restarts_its_own_job_takes_its_next_step_next_pass
    program = game do
      screen :bitmap
      steps = 0
      each_pass(:restarting) do |job|
        steps += 1
        job.stop
        job.start
      end
      turn = 0
      game_loop do
        turn += 1
        each_pass(:restarting).start if turn == 2
      end
    end

    assert_equal [0, 0, 1, 2, 3, 4], steps_by_turn(program, 6)
  end

  # The routine that starts a job comes round to itself here, two jobs deep.
  def test_two_jobs_whose_steps_start_each_other
    program = game do
      screen :bitmap
      steps = 0
      each_pass(:there) do |job|
        steps += 1
        job.stop
        each_pass(:back).start
      end
      each_pass(:back) do |job|
        steps += 10
        job.stop
        each_pass(:there).start
      end
      turn = 0
      game_loop do
        turn += 1
        each_pass(:there).start if turn == 2
      end
    end

    assert_equal [0, 0, 11, 22, 33, 44], steps_by_turn(program, 6)
  end

  # The routine that takes the step comes round to itself through a func of the game's.
  def test_a_step_that_starts_its_job_again_through_a_func
    program = game do
      screen :bitmap
      steps = 0
      each_pass(:walk) do |job|
        steps += 1
        job.stop
        call :again
      end
      func(:again) { each_pass(:walk).start if steps < 4 }
      turn = 0
      game_loop do
        turn += 1
        each_pass(:walk).start if turn == 2
      end
    end

    assert_equal [0, 0, 1, 2, 3, 4, 4], steps_by_turn(program, 7)
  end

  def test_each_pass_needs_a_block_to_make_a_step
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { each_pass } }

    assert_match(/needs a block/, error.message)
  end

  def test_a_step_named_twice_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        each_pass(:walk) {}
        each_pass(:walk) {}
      end
    end

    assert_match(/each_pass :walk/, error.message)
  end

  def test_asking_for_a_step_that_is_not_there_says_so
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { each_pass(:walk) } }

    assert_match(/no `each_pass :walk`/, error.message)
  end
end
