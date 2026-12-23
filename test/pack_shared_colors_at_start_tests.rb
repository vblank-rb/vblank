# frozen_string_literal: true

require "test_helper"
require "shares_pack_colors_game"

# The game of SharesPackColorsGame with its pack left out, held to the all-in-one build. Only a
# build for a computer leaves its pack out, so the game as C, JavaScript and Ruby each include
# this.
module PackSharedColorsAtStartTests
  include SharesPackColorsGame

  def test_left_out
    Dir.mktmpdir do |folder|
      assert_plays_as_all_in_one(color_original(folder), game_player)
    end
  end

  private def assert_plays_as_all_in_one(from, player)
    options = lambda do |out|
      VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: out)
    end
    whole = shares_pack_built(from, options: options.(false))
    left = shares_pack_built(from, options: options.(true))
    (2..8).each do |frames|
      a = player.class.new.run(whole.first, frames: frames).screen
      b = player.class.new.hand_file(whole.last).run(left.first, frames: frames).screen
      assert_equal a.to_a, b.to_a, "after #{frames} frames"
    end
  end
end
