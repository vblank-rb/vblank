# frozen_string_literal: true

require "test_helper"

# A local of setup set again after a line that plays code reading it holds, for that code, the
# number it had when Ruby ran the line: the later write is a store at its own place in setup,
# not the start of the variable.
class TestLocalSetAgainAfterPlayedLine < Minitest::Test
  PASSES = 6

  private def seen_by_pass(&game)
    program = VBlank.game("SETAGAIN", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    run = game_player
    seen = []
    run.each_vblank { seen << [run[:pos], run[:speed]] }
    run.run(program, frames: PASSES)
    seen
  end

  def test_a_speed_set_after_a_repeat_that_called_the_routine_is_stored_there
    seen = seen_by_pass do
      screen :bitmap
      pos = 100
      speed = 2
      func :move do
        pos += speed
        speed = -speed if pos > 230 || pos < 10
      end
      repeat(66) { call :move }
      speed = 100
      game_loop { call :move }
    end

    pos = 100
    speed = 2
    move = lambda do
      pos += speed
      speed = -speed if pos > 230 || pos < 10
    end
    66.times { move.call }
    speed = 100
    # Each frame's blank is read before the pass that follows it, so the first is setup's end.
    expected = Array.new(PASSES) { [pos, speed].tap { move.call } }

    assert_equal expected, seen
  end

  # `speed` is 2 for the repeat's calls, then 5, then the block makes it 7, with nothing played.
  def test_a_speed_set_again_by_a_block_after_its_last_line_holds_the_number_the_block_left
    seen = seen_by_pass do
      screen :bitmap
      pos = 100
      speed = 2
      func :move do
        pos += speed
        speed = -speed if pos > 230 || pos < 10
      end
      repeat(3) { call :move }
      speed = 5
      2.times { speed += 1 }
      game_loop { call :move }
    end

    pos = 100
    speed = 2
    3.times { pos += speed }
    speed = 7
    expected = Array.new(PASSES) { [pos, speed].tap { pos += speed } }

    assert_equal expected, seen
  end

  # `speed` is 2 for the first repeat's calls, 5 for the second's, then the block makes it 7 after a
  # played line: the game plays each call with the number it had, and ends setup on 7.
  def test_a_speed_set_again_by_a_block_after_a_played_line_holds_each_number_for_its_calls
    seen = seen_by_pass do
      screen :bitmap
      pos = 100
      speed = 2
      func :move do
        pos += speed
        speed = -speed if pos > 230
      end
      repeat(3) { call :move }
      speed = 5
      repeat(3) { call :move }
      2.times { speed += 1 }
      game_loop { call :move }
    end

    pos = 100 + (3 * 2) + (3 * 5)
    speed = 7
    expected = Array.new(PASSES) { [pos, speed].tap { pos += speed } }

    assert_equal expected, seen
  end

  # A local that played code only reads is not a variable of the game, but it still holds one
  # number for a call made before the write and another for one made after it.
  def test_a_step_only_read_by_a_routine_holds_each_number_for_the_calls_made_with_it
    program = VBlank.game("SETREAD", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      total = 0
      step = 2
      func(:bump) { total += step }
      call :bump
      step = 5
      game_loop { call :bump }
    end.program(console: game_console)
    run = game_player
    seen = []
    run.each_vblank { seen << run[:total] }
    run.run(program, frames: 4)

    assert_equal [2, 7, 12, 17], seen
  end
end
