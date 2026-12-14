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

# A long method that calls no routine of any pool, which two pools' routines both call.
class SharedThinker
  game_variables :tries, saved: false

  def initialize = @tries = 0

  attr_reader :tries

  def long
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

  def test_two_pools_may_call_the_same_long_method
    built = VBlank.game("TWOPOOLS", consoles: [game_console], plain_ruby: :compiled) do
      shared = SharedThinker.new
      total = 0
      guards = pool :guard, x: 0, capacity: 2
      dogs = pool :dog, x: 0, capacity: 2
      guards.func(:guard_think) { |_guard| shared.long }
      dogs.func(:dog_think) { |_dog| shared.long }
      guards.spawn(x: 0)
      dogs.spawn(x: 0)
      game_loop do
        guards.each { |_guard| call :guard_think }
        dogs.each { |_dog| call :dog_think }
        total = shared.tries
      end
    end
    run = game_player.run(built.program(console: game_console), frames: 1)

    assert_equal 84, run[:total]
  end

  def test_a_long_method_that_calls_a_pool_routine_is_still_refused_outside_a_walk
    error = assert_raises(ArgumentError) do
      VBlank.game("OUTSIDE", consoles: [game_console], plain_ruby: :compiled) do
        thinker = GuardThinker.new(build: self)
        guards = pool :guard, x: 0, capacity: 2
        guards.func(:guard_try_dir) { |guard| guard.x += 1 }
        guards.func(:guard_select_dir) { |_guard| thinker.pick_direction }
        guards.spawn(x: 0)
        game_loop do
          guards.each { |_guard| call :guard_select_dir }
          thinker.pick_direction
        end
      end.program(console: game_console)
    end

    assert_match(/outside a walk of `pool :guard`/, error.message)
  end

  def test_a_long_method_called_from_a_plain_routine_is_refused_too
    error = assert_raises(ArgumentError) do
      VBlank.game("PLAINOUT", consoles: [game_console], plain_ruby: :compiled) do
        thinker = GuardThinker.new(build: self)
        guards = pool :guard, x: 0, capacity: 2
        guards.func(:guard_try_dir) { |guard| guard.x += 1 }
        guards.func(:guard_select_dir) { |_guard| thinker.pick_direction }
        guards.spawn(x: 0)
        func(:outside_a_walk) { thinker.pick_direction }
        game_loop do
          guards.each { |_guard| call :guard_select_dir }
          call :outside_a_walk
        end
      end.program(console: game_console)
    end

    assert_match(/outside a walk of `pool :guard`/, error.message)
  end
end
