# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A timer's `on_tick` block is game code the cartridge runs at each tick. On the compiler it is walked like the
# block of `every`, not run once while the game builds.
class TestTimerBlocks < Minitest::Test
  include RubyAnswers

  # A timer at 60 a second ticks once a pass.
  def test_on_tick_plays_once_a_tick
    player = played_game(5, :compiled) do
      m = 0
      tm = timer(:beat, per_second: 60)
      tm.on_tick { m += 100 }
      game_loop { wait_vblank }
    end

    assert_equal 500, player[:m]
  end

  # The timer owns the block from power-on wherever the line is written (Timer#on_tick), so a line
  # in the game loop registers it once, not again on each pass: five passes of a timer that ticks
  # once a pass add 100 five times, not fifteen.
  def test_on_tick_written_in_the_game_loop_is_registered_once
    player = played_game(5, :compiled) do
      m = 0
      tm = timer(:beat, per_second: 60)
      game_loop do
        wait_vblank
        tm.on_tick { m += 100 }
      end
    end

    assert_equal 500, player[:m]
  end

  # A timer at 120 a second ticks twice a pass: six passes run 12 ticks of 3.
  def test_on_tick_runs_for_each_tick_of_a_faster_timer
    player = played_game(6, :compiled) do
      m = 0
      k = 0
      tm = timer(:beat, per_second: 120)
      tm.on_tick { m += 3 }
      game_loop { wait_vblank; k += 1 }
    end

    assert_equal 36, player[:m]
  end

  # A tick runs between any two lines, so a place of Arrays given another Array in a tick is refused: it names no list,
  # and a line of the game could be part way through reading the place.
  def test_a_place_of_arrays_given_another_array_in_a_tick_is_refused
    refused("tick @a = @b", /A timer.s `on_tick` block that gives a place another Array/, on: :compiled) do
      tick = timer :tick, per_second: 120
      @a = [1]
      @b = [2]
      k = 0
      tick.on_tick { @a = @b }
      game_loop { k += 1; @a[0] += k; @b = [k] if k == 3 }
    end
  end

  def test_a_tick_that_writes_an_array_the_game_changes_is_refused
    refused("tick xs[0] += 1", /A timer.s `on_tick` block that uses the Array `xs`/, on: :compiled) do
      tick = timer :tick, per_second: 120
      xs = [1]
      k = 0
      tick.on_tick { xs[0] += 1 }
      game_loop { k += 1; xs[0] = k }
    end
  end

  # A local the block writes is its own each tick, as in any block of game code.
  def test_on_tick_block_keeps_its_own_locals
    player = played_game(4, :compiled) do
      total = 0
      tm = timer(:beat, per_second: 60)
      tm.on_tick do
        step = 2
        step += 1
        total += step
      end
      game_loop { wait_vblank }
    end

    assert_equal 12, player[:total]
  end

  # `every` and `after` in the game loop run their block on the beat they name: every 2nd pass, and
  # once on the 3rd.
  def test_every_and_after_run_on_their_beat
    player = played_game(8, :compiled) do
      m = 0
      n = 0
      game_loop do
        every(2) { m += 1 }
        after(3) { n += 5 }
        wait_vblank
      end
    end

    assert_equal [4, 5], [player[:m], player[:n]]
  end
end
