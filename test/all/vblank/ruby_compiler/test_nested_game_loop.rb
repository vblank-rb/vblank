# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `game_loop` written in the body of the game's own loop, or of a `func` or a scene, is a loop of
# its own that takes the game over from the pass that enters it: a title screen that hands the game
# to a loop of its own on a press. In the block of any other verb it is refused.
class TestNestedGameLoop < Minitest::Test
  include RubyAnswers

  # The game of the block, played +frames+ frames with +press+ held, as the player it is built for.
  private def played(frames: 6, press: nil, &game)
    program = VBlank.game("NESTEDLOOP", consoles: [game_console], plain_ruby: :compiled, &game).program(console: game_console)
    player = game_player
    player.hold(press) if press
    player.run(program, frames: frames)
    player
  end

  def test_a_game_loop_entered_on_a_press_runs_each_frame_after_it
    player = played(press: :down) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      outer = var :outer, 0
      inner = var :inner, 0
      game_loop do
        outer += 1
        game_loop { inner += 1 } if held(:down)
      end
    end

    assert_equal 1, player[:outer]
    assert_equal 5, player[:inner]
  end

  def test_a_game_loop_never_entered_leaves_the_outer_loop_running
    player = played do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      outer = var :outer, 0
      inner = var :inner, 0
      game_loop do
        outer += 1
        game_loop { inner += 1 } if held(:down)
      end
    end

    assert_equal 6, player[:outer]
    assert_equal 0, player[:inner]
  end

  # The inner loop reads the buttons for itself: a press that comes while it runs is seen by it.
  def test_the_inner_loop_reads_a_press
    player = played(press: :down) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      inner = var :inner, 0
      pressed_inside = var :pressed_inside, 0
      game_loop do
        game_loop do
          inner += 1
          pressed_inside += 1 if held(:down)
        end
      end
    end

    assert_equal 5, player[:inner]
    assert_equal 5, player[:pressed_inside]
  end

  # The loop is entered from inside a `while`, and from inside a counted loop of the outer pass.
  def test_a_game_loop_entered_from_a_while
    player = played do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      inner = var :inner, 0
      step = var :step, 0
      game_loop do
        step += 1
        n = 0
        while n < 1
          n += 1
          game_loop { inner += 1 } if step == 2
        end
      end
    end

    assert_equal 2, player[:step]
    assert_equal 4, player[:inner]
  end

  def test_a_game_loop_entered_from_a_counted_loop
    player = played do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      inner = var :inner, 0
      step = var :step, 0
      game_loop do
        step += 1
        2.times { game_loop { inner += 1 } if step == 2 }
      end
    end

    assert_equal 2, player[:step]
    assert_equal 4, player[:inner]
  end

  # In a `func`, a loop is the func's: once the func is called the game stays in it.
  def test_a_game_loop_in_a_func_runs_each_frame_after_the_func_is_called
    player = played do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      outer = var :outer, 0
      inner = var :inner, 0
      func(:main) do
        outer += 1
        game_loop { inner += 1 }
      end
      game_loop { call :main }
    end

    assert_equal 1, player[:outer]
    assert_equal 5, player[:inner]
  end

  # A routine that runs once a frame or from an interrupt cannot hold a loop that never ends: it is
  # refused, whether the loop is written in it or in a func or scene it calls, however the call is
  # made, and wherever the verb is written. The words name the line of the loop and the verb.
  FILE = "test_nested_game_loop\\.rb"

  private def refused_at(name, line, phrase, &game)
    refused(name, /#{FILE}:#{line}: A game_loop cannot run #{phrase}/, on: :compiled, &game)
  end

  def test_a_game_loop_in_once_a_frame_written_in_the_game_loop_is_refused
    refused_at("once_a_frame in game_loop", __LINE__ + 3, "inside once_a_frame\\. once_a_frame runs once each frame") do
      n = 0
      game_loop do
        once_a_frame { game_loop { n += 1 } }
        n += 1
      end
    end
  end

  def test_a_game_loop_in_once_a_frame_written_in_setup_is_refused
    refused_at("once_a_frame in setup", __LINE__ + 2, "inside once_a_frame") do
      n = 0
      once_a_frame { game_loop { n += 1 } }
      game_loop { n += 1 }
    end
  end

  def test_a_game_loop_in_each_pass_written_in_the_game_loop_is_refused
    refused_at("each_pass in game_loop", __LINE__ + 3, "inside each_pass\\. each_pass runs once each pass") do
      n = 0
      game_loop do
        each_pass { game_loop { n += 1 } }
        n += 1
      end
    end
  end

  def test_a_game_loop_in_each_pass_written_in_setup_is_refused
    refused_at("each_pass in setup", __LINE__ + 2, "inside each_pass") do
      n = 0
      each_pass { game_loop { n += 1 } }
      game_loop { n += 1 }
    end
  end

  def test_once_a_frame_calling_a_func_with_a_game_loop_is_refused
    refused_at("once_a_frame calls a func with a loop", __LINE__ + 2, "inside :hold, which once_a_frame calls") do
      n = 0
      func(:hold) { game_loop { n += 1 } }
      once_a_frame { call :hold }
      game_loop { n += 1 }
    end
  end

  def test_each_pass_calling_a_func_with_a_game_loop_through_another_func_is_refused
    refused_at("each_pass calls a func that calls a func with a loop", __LINE__ + 2, "inside :hold, which each_pass calls") do
      n = 0
      func(:hold) { game_loop { n += 1 } }
      func(:via) { call :hold }
      each_pass { call :via }
      game_loop { n += 1 }
    end
  end

  def test_a_game_loop_in_a_timer_tick_is_refused
    refused_at("on_tick { game_loop { } }", __LINE__ + 3, "inside on_tick\\. on_tick runs each time the timer ticks") do
      n = 0
      ticks = timer :ticks, per_second: 2
      ticks.on_tick { game_loop { n += 1 } }
      game_loop { n += 1 }
    end
  end

  def test_a_game_loop_in_a_func_called_from_a_timer_tick_is_refused
    refused_at("on_tick calls a func with a loop", __LINE__ + 2, "inside :hold, which on_tick calls") do
      n = 0
      func(:hold) { game_loop { n += 1 } }
      ticks = timer :ticks, per_second: 2
      ticks.on_tick { call :hold }
      game_loop { n += 1 }
    end
  end

  # A scene picked by a test on a number, a call that names its routines in a Hash, and a call
  # through a name the game picks as it runs all reach the routine too.
  def test_once_a_frame_choosing_a_scene_with_a_game_loop_by_a_case_is_refused
    refused_at("once_a_frame cases to a scene with a loop", __LINE__ + 8, "inside the scene :looping, which once_a_frame calls") do
      n = 0
      mode = var :mode, 0
      once_a_frame do
        case mode
        when 0 then call :looping
        end
      end
      scene(:looping) { game_loop { n += 1 } }
      game_loop { call({ 0 => :looping }, number: mode) }
    end
  end

  def test_once_a_frame_calling_one_of_two_funcs_one_with_a_game_loop_is_refused
    refused_at("once_a_frame calls one of two funcs", __LINE__ + 4, "inside :second, which once_a_frame calls") do
      n = 0
      pick = var :pick, 0
      func(:first) { n += 1 }
      func(:second) { game_loop { n += 1 } }
      once_a_frame { call({ 0 => :first, 1 => :second }, number: pick) }
      game_loop { n += 1 }
    end
  end

  # `every`, `after` and `inside` run where the game is, so a loop in them is the game's own loop.
  def test_a_game_loop_in_every_runs_each_frame_after_it
    player = played(frames: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      inner = var :inner, 0
      outer = var :outer, 0
      game_loop do
        outer += 1
        every(2) { game_loop { inner += 1 } }
      end
    end

    assert_equal 2, player[:outer]
    assert_equal 6, player[:inner]
  end

  def test_a_game_loop_in_after_runs_each_frame_after_it
    player = played(frames: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [16, 16]
      inner = var :inner, 0
      outer = var :outer, 0
      game_loop do
        outer += 1
        after(2) { game_loop { inner += 1 } }
      end
    end

    assert_equal 2, player[:outer]
    assert_equal 6, player[:inner]
  end

  def test_a_game_loop_in_inside_runs_each_frame
    player = played do
      screen :bitmap
      inner = var :inner, 0
      game_loop do
        inside(0, 0, 40, 40) { game_loop { inner += 1 } }
      end
    end

    assert_equal 5, player[:inner]
  end
end
