# frozen_string_literal: true

require "test_helper"

# `count` given a block counts the live things the block is true of, as Ruby's `count` does.
class TestPoolCountByABlock < Minitest::Test
  def test_count_by_a_block_counts_only_what_the_block_is_true_of
    program = VBlank.game("POOLCOUNT", consoles: [game_console]) do
      screen :bitmap
      far = all = none = every = 0
      guards = pool :guard, x: 0, capacity: 4
      guards.spawn(x: 0)
      guards.spawn(x: 10)
      game_loop do
        far = guards.count { |g| g.x > 5 }
        all = guards.count
        none = guards.count { |g| g.x > 50 }
        every = guards.count { |g| g.x >= 0 }
      end
    end.program(console: game_console)
    run = game_player.run(program, frames: 3)

    assert_equal [1, 2, 0, 2], [run.var(:far), run.var(:all), run.var(:none), run.var(:every)]
  end

  # A block-taking method of an Array that a pool does not build is refused at its line, never
  # answered as if the block were not there.
  def test_a_block_method_a_pool_does_not_build_is_refused_naming_the_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("POOLANY", consoles: [game_console]) do
        screen :bitmap
        found = 0
        guards = pool :guard, x: 0, capacity: 4
        game_loop { found = guards.sum { |g| g.x } }
      end.program(console: game_console)
    end

    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 4}"
    assert_includes error.message, "`sum`"
  end

  def test_count_given_a_value_says_what_to_write
    error = assert_raises(ArgumentError) do
      VBlank.game("POOLCOUNTARG", consoles: [game_console]) do
        screen :bitmap
        found = 0
        guards = pool :guard, x: 0, capacity: 4
        game_loop { found = guards.count(3) }
      end.program(console: game_console)
    end

    assert_includes error.message, "takes no value"
    assert_includes error.message, "count { |thing| test }"
  end
end
