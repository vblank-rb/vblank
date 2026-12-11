# frozen_string_literal: true

require "test_helper"

# A Hash written in a method the game walks, `{ at: list }`, holds what is given as Ruby holds
# it, and a key is read from it while building.
class TestHashWrittenAsTheGamePlays < Minitest::Test
  class Reader
    def initialize(places) = @state = { at: places, step: 2 }

    def advance(channel) = @state.fetch(:at)[channel] += @state.fetch(:step)
  end

  def test_a_list_kept_in_a_hash_field_is_changed_through_it
    game = VBlank.game("HASHES", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      places = Array.new(2, 0)
      game_loop { Reader.new(places).advance(1) }
    end
    player = game_player
    player.run(game.checked_program(err: nil, console: game_console), frames: 3)

    assert_equal [0, 6], player.list(:places)
  end
end
