# frozen_string_literal: true

require "test_helper"

# A guard's thinking, kept in a class: a long method that picks a direction and asks a routine of
# the pool to try it.
class GuardThinker
  game_variables :tries, :picked, saved: false

  def initialize(build:)
    @b = build
    @tries = 0
    @picked = 0
  end

  # More than forty statements, so the compiler makes the body a routine of its own.
  def pick_direction
    @picked = 0
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @b.call :guard_try_dir if @picked.zero?
  end
end

# A routine of a pool called from a long method, that is called from another routine of the pool.
class TestPoolRoutineCalledInALongMethod < Minitest::Test
  def test_a_long_method_called_by_a_pool_routine_may_call_another
    built = VBlank.game("GUARDS", consoles: [game_console], plain_ruby: :compiled) do
      thinker = GuardThinker.new(build: self)
      tried = 0
      guards = pool :guard, x: 0, capacity: 2
      guards.func(:guard_try_dir) { |guard| guard.x += 1; tried += 1 }
      guards.func(:guard_select_dir) { |_guard| thinker.pick_direction }
      guards.spawn(x: 0)
      guards.spawn(x: 10)
      game_loop do
        guards.each { |_guard| call :guard_select_dir }
      end
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 4, run[:tried]
  end
end
