# frozen_string_literal: true

require "test_helper"

# A group of guards that is cleared and filled again, as a floor is set up afresh.
class GuardGroup
  def initialize(build)
    @pool = build.pool :guard, x: 0, capacity: 4
  end

  def refill(count)
    @pool.each(&:remove)
    count.times { |at| @pool.spawn(x: at * 10) }
  end

  def size = @pool.count
end

# `pool.each(&:remove)` takes each thing out, as the block `{ |thing| thing.remove }` does.
class TestPoolEachGivenASymbolBlock < Minitest::Test
  def test_each_with_a_symbol_block_removes_every_thing
    built = VBlank.game("REFILL", consoles: [game_console], plain_ruby: :compiled) do
      group = GuardGroup.new(self)
      left = 0
      pass = 0
      game_loop do
        group.refill(3) if pass.zero?
        group.refill(2) if pass == 1
        pass += 1
        left = group.size
      end
    end
    run = game_player.run(built.program(console: game_console), frames: 3)

    assert_equal 2, run[:left]
  end

  def test_each_with_a_symbol_block_while_the_game_is_set_up
    built = VBlank.game("REFILLUP", consoles: [game_console], plain_ruby: :compiled) do
      group = GuardGroup.new(self)
      group.refill(3)
      group.refill(2)
      left = 0
      game_loop { left = group.size }
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 2, run[:left]
  end

  def test_each_with_no_block_is_refused_naming_its_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("NOBLOCK", consoles: [game_console], plain_ruby: :compiled) do
        guards = pool :guard, x: 0, capacity: 2
        guards.each
        game_loop { wait_vblank }
      end.program(console: game_console)
    end

    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 5}"
    assert_includes error.message, "block"
  end
end
