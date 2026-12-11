# frozen_string_literal: true

require "test_helper"

# A verb of a game's own pack (`uses`) that is given a block and yields to it: the block is walked
# where the verb yields, under the verb's own tests.
class TestPackVerbGivenABlock < Minitest::Test
  module Taps
    def when_a_held(amount)
      yield amount if held(:a)
    end
  end

  private def count_after(frames, held:)
    game = VBlank.game("TAPS", consoles: [game_console], plain_ruby: :compiled) do
      uses Taps
      screen :bitmap
      count = 0
      game_loop do
        when_a_held(3) { |amount| count += amount }
      end
    end
    player = game_player.input_each_frame { |_frame| held }
    player.run(game.checked_program(err: nil, console: game_console), frames: frames)
    player[:count]
  end

  def test_the_block_runs_each_frame_the_verb_yields
    assert_equal 9, count_after(3, held: [:a])
  end

  def test_the_block_does_not_run_where_the_verb_does_not_yield
    assert_equal 0, count_after(3, held: [])
  end
end
