# frozen_string_literal: true

require "test_helper"

# `is_a?` of an Array, a Hash or a Range that setup made is answered while building.
class TestKindAskedOfACollection < Minitest::Test
  def test_is_a_of_an_array_a_hash_and_a_range_is_known
    game = VBlank.game("KINDS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      places = [4, 5]
      table = { a: 1 }
      count = 0
      game_loop do
        count += 1 if places.is_a?(Array)
        count += 10 if table.is_a?(Hash)
        count += 100 if (1..3).is_a?(Range)
        count += 1000 if places.is_a?(Hash)
      end
    end
    player = game_player
    player.run(game.checked_program(err: nil, console: game_console), frames: 2)

    assert_equal 222, player[:count]
  end
end
