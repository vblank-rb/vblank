# frozen_string_literal: true

require "test_helper"

# `things.each(&:name)` on a pool calls the thing's method of that name on each live thing, as the
# written-out block `things.each { |thing| thing.name }` does.
class TestPoolEachSymbolBlock < Minitest::Test
  private def played(passes, &game)
    built = VBlank.game("EACHSYMBOL", consoles: [game_console], plain_ruby: :compiled, &game)
    game_player.run(built.program(console: game_console), frames: passes)
  end

  def test_each_with_a_symbol_removes_every_thing
    run = played(2) do
      screen :bitmap
      left = -1
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        things.each(&:remove)
        left = things.count
      end
    end

    assert_equal 0, run[:left]
  end

  def test_each_with_a_symbol_acts_on_each_thing_it_walks
    run = played(2) do
      screen :bitmap
      seen = 0
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        things.each(&:remove)
        things.spawn(x: 5)
        seen = things.count
      end
    end

    assert_equal 1, run[:seen]
  end
end
