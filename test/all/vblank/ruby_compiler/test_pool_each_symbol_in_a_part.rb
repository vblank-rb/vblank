# frozen_string_literal: true

require "test_helper"

# A part that keeps a pool and clears it with `@pool.each(&:remove)`, then fills it again.
class GuardLikePool
  def initialize(builder)
    @b = builder
    @pool = kept { @b.pool :guard, x: 0, hp: 0, capacity: 6 }
    @homes = [3, 5, 9]
  end

  def refill(counts)
    @pool.each(&:remove)
    @homes.each_with_index do |home, at|
      counts[:slot] = at
      if home > 4
        @pool.spawn x: home, hp: 2
        counts[:total] += 1
      end
    end
  end

  def count = @pool.count

  private

  def kept = yield
end

# `@pool.each(&:remove)` in a method of a part, a pool kept in an ivar.
class TestPoolEachSymbolInAPart < Minitest::Test
  private def played(passes, &game)
    built = VBlank.game("EACHPART", consoles: [game_console], plain_ruby: :compiled, &game)
    game_player.run(built.program(console: game_console), frames: passes)
  end

  def test_a_pool_cleared_and_filled_again_each_pass
    run = played(3) do
      screen :bitmap
      alive = 0
      total = 0
      counts = { slot: 0, total: 0 }
      guards = GuardLikePool.new(self)
      game_loop do
        guards.refill(counts)
        alive = guards.count
        total = counts[:total]
      end
    end

    assert_equal 2, run[:alive]
    assert_equal 6, run[:total]
  end
end
