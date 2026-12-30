# frozen_string_literal: true

require "test_helper"
require "stringio"

# A counter that a method of its own steps, on the beat of an `every`.
class TimerAboveLoopBlinker
  attr_reader :blinks

  def initialize(game)
    @game = game
    @blinks = 0
  end

  def update = @game.every(10) { @blinks += 1 }
end

# `every` and `after` count the passes that reach their line. A line above `game_loop` runs once,
# as the game starts, so its block never runs, and the build says so.
class TestTimerAboveGameLoopGuardrail < Minitest::Test
  # What the build of +block+ says as it stops.
  private def refused(&block)
    err = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("ABOVE", console: :gba, code: "ZABV", maker: "01", out: StringIO.new, err: err, &block)
    end
    err.string
  end

  # The beats counted by frame 45 of the game +block+ writes, which keeps them in +beats+.
  private def beats(&block)
    program = VBlank.game("BEATS", consoles: [game_console], &block)
                    .program(console: game_console, variant: VBlank::Testing.variant)
    game_player.run(program, frames: 45)[:beats]
  end

  def test_an_every_above_the_game_loop_is_refused_at_its_line
    message = refused do
      beats = 0
      every(10) { beats += 1 }
      game_loop { beats += 0 }
    end

    assert_match(/`every` is above the `game_loop`/, message)
    assert_match(/test_ir_guardrail_timer_above_game_loop\.rb:#{__LINE__ - 5}/, message)
  end

  def test_an_after_above_the_game_loop_is_refused
    message = refused do
      beats = 0
      after(2, :seconds) { beats += 1 }
      game_loop { beats += 0 }
    end

    assert_match(/`after` is above the `game_loop`/, message)
  end

  def test_an_every_under_a_test_above_the_game_loop_is_refused
    message = refused do
      beats = 0
      every(10) { beats += 1 } if beats == 0
      game_loop { beats += 0 }
    end

    assert_match(/`every` is above the `game_loop`/, message)
  end

  def test_an_every_in_the_game_loop_counts
    assert_equal(4, beats do
      beats = 0
      game_loop { every(10) { beats += 1 } }
    end)
  end

  def test_an_every_in_a_scene_the_loop_runs_counts
    assert_equal(4, beats do
      beats = 0
      mode = :level
      scene(:level) { every(10) { beats += 1 } }
      game_loop { call mode }
    end)
  end

  def test_an_every_in_a_routine_written_above_the_loop_counts
    assert_equal(4, beats do
      beats = 0
      func(:tick) { every(10) { beats += 1 } }
      game_loop { call :tick }
    end)
  end

  def test_an_every_in_a_job_of_each_pass_counts
    assert_equal(4, beats do
      beats = 0
      ticking = each_pass(:ticking) { every(10) { beats += 1 } }
      ticking.start
      game_loop { beats += 0 }
    end)
  end

  def test_an_every_in_a_method_the_loop_calls_counts
    assert_equal(4, beats do
      beats = 0
      blinker = TimerAboveLoopBlinker.new(self)
      game_loop do
        blinker.update
        beats = blinker.blinks
      end
    end)
  end

  # A `once_a_frame` body runs on every frame wherever it is written.
  def test_an_every_in_a_once_a_frame_above_the_loop_counts
    assert_equal(4, beats do
      beats = 0
      once_a_frame { every(10) { beats += 1 } }
      game_loop { beats += 0 }
    end)
  end

  # A program with no `game_loop` has nothing for a line to be above.
  def test_a_game_with_no_game_loop_is_not_refused
    VBlank.build("ONCE", console: :gba, code: "ZABV", maker: "01", out: StringIO.new, err: StringIO.new) do
      beats = 0
      every(1) { beats += 1 }
      halt
    end
  end
end
