# frozen_string_literal: true

require "test_helper"

# A long method that walks the pool itself and asks each thing for a job of the pool: the walk
# is its own, so the routine the compiler makes of its body is a plain routine.
class FallenSearcher
  game_variables :tries, saved: false

  def initialize(build:, pool:)
    @b = build
    @pool = pool
    @tries = 0
  end

  # The compiler makes this body a routine of its own, as it is long.
  def take_item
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
    @pool.each { |guard| @b.call :guard_drop if guard.x > 5 }
  end
end

class TestLongMethodHoldingItsOwnPoolWalk < Minitest::Test
  def test_a_plain_routine_calling_a_long_method_that_walks_the_pool_builds_and_plays
    built = VBlank.game("FALLEN", consoles: [game_console], plain_ruby: :compiled) do
      dropped = 0
      guards = pool :guard, x: 0, capacity: 2
      guards.func(:guard_drop) { |guard| guard.x -= 1; dropped += 1 }
      guards.spawn(x: 0)
      guards.spawn(x: 10)
      searcher = FallenSearcher.new(build: self, pool: guards)
      func(:search_fallen) { searcher.take_item }
      game_loop { call :search_fallen }
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 2, run[:dropped]
  end
end
