# frozen_string_literal: true

require "test_helper"

# A guard's turn, in a method of more than forty statements, that asks for a job of the pool.
class TurnTaker
  game_variables :tries, saved: false

  def initialize(build:)
    @b = build
    @tries = 0
  end

  # The compiler makes this body a routine of its own, as it is long.
  def take_turn(guard)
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
    @tries += 1
    @tries += 1
    @tries += 1
    @tries += 1
    @b.call :guard_looks if guard.x < 100
  end
end

# A routine of a pool called from a long method that a plain routine walks the pool to run: the walk
# is the plain routine's, and the long method's own routine is made inside it.
class TestPoolRoutineCalledFromAWalkInAPlainRoutine < Minitest::Test
  def test_a_long_method_called_in_a_walk_of_a_plain_routine_may_call_a_pool_routine
    built = VBlank.game("TURNS", consoles: [game_console], plain_ruby: :compiled) do
      taker = TurnTaker.new(build: self)
      looked = 0
      guards = pool :guard, x: 0, capacity: 2
      guards.func(:guard_looks) { |guard| guard.x += 1; looked += 1 }
      guards.spawn(x: 0)
      guards.spawn(x: 10)
      func(:thinking) { guards.each { |guard| taker.take_turn(guard) } }
      game_loop do
        call :thinking
      end
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 4, run[:looked]
  end
end
