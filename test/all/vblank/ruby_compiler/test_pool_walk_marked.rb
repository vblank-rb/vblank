# frozen_string_literal: true

require "test_helper"

# A walk of a pool is marked on its loop (IR::WalkShape), which is how a lowering knows it is
# one. The walk written in a game is marked as the walk run while building is.
class TestPoolWalkMarked < Minitest::Test
  private def walks_of(&game)
    program = VBlank.game("WALKMARK", consoles: %i[gba], plain_ruby: :compiled, &game).program(console: :gba)
    program.walk.filter_map { |node| node.pool_walk if node.kind == :repeat }
  end

  def test_a_walk_in_the_game_loop_is_marked_with_the_links_it_follows
    walks = walks_of do
      screen :bitmap
      things = pool :thing, x: 0, capacity: 4
      game_loop do
        things.each { |t| t.x += 1 }
        things.each(newest_first: true) { |t| t.x -= 1 }
        halt
      end
    end

    assert_equal [VBlank::DSL::Pool.next_list(:thing), VBlank::DSL::Pool.prev_list(:thing)], walks.map(&:links)
    assert(walks.all? { |walk| walk.pool == :thing })
  end
end
