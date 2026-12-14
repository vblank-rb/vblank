# frozen_string_literal: true

require "test_helper"

# A routine of a pool works on one thing, so a call from outside any walk of the pool is the
# author's mistake at one line, and the error names it.
class TestPoolRoutineCalledOutsideAWalkNamesItsLine < Minitest::Test
  def test_the_error_names_the_game_file_and_line_of_the_call
    error = assert_raises(ArgumentError) do
      VBlank.game("OUTSIDE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        guards = pool :guard, x: 0, capacity: 2
        guards.func(:try_dir) { |guard| guard.x += 1 }
        game_loop do
          call :try_dir
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "is outside a walk"
    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 6}"
  end

  def test_a_call_in_the_game_loop_beside_a_walk_is_refused
    error = assert_raises(ArgumentError) do
      VBlank.game("BESIDE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        guards = pool :guard, x: 0, capacity: 2
        guards.func(:try_dir) { |guard| guard.x += 1 }
        guards.spawn(x: 0)
        game_loop do
          guards.each { |_guard| call :try_dir }
          call :try_dir
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "is outside a walk"
  end

  def test_a_call_in_a_scene_beside_a_walk_is_refused
    assert_raises(ArgumentError) do
      VBlank.game("SCENEOUT", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        guards = pool :guard, x: 0, capacity: 2
        guards.func(:try_dir) { |guard| guard.x += 1 }
        guards.spawn(x: 0)
        scene :play do
          guards.each { |_guard| call :try_dir }
          call :try_dir
        end
        game_loop { call :play }
      end.program(console: game_console)
    end
  end
end
