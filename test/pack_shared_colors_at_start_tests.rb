# frozen_string_literal: true

require "test_helper"
require "shares_pack_colors_game"
require "pack_first_color_solid_tests"
require "named_console_runs"

# The game of SharesPackColorsGame with its pack left out, held to the all-in-one build. Only a
# build for a computer leaves its pack out, so the game as C, JavaScript and Ruby each include
# this, and each names its own checked run of a console in #named_console_run.
module PackSharedColorsAtStartTests
  include SharesPackColorsGame

  def test_left_out
    Dir.mktmpdir do |folder|
      assert_plays_as_all_in_one(color_original(folder), game_player, solid: false)
    end
  end

  # `first_color_solid:` is the Color's, so the games are built for it on every console's run.
  def test_left_out_with_place_zero_a_colour
    Dir.mktmpdir do |folder|
      from = color_original(folder, PackFirstColorSolidGames::SOLID_SCREEN)
      assert_plays_as_all_in_one(from, named_console_run, solid: true, console: :gbc)
    end
  end

  private def assert_plays_as_all_in_one(from, player, solid:, console: nil)
    options = lambda do |out|
      VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: out, console: console)
    end
    whole = shares_pack_built(from, options: options.(false), solid: solid)
    left = shares_pack_built(from, options: options.(true), solid: solid)
    (2..8).each do |frames|
      a = player.class.new.run(whole.first, frames: frames).screen
      b = player.class.new.hand_file(whole.last).run(left.first, frames: frames).screen
      assert_equal a.to_a, b.to_a, "after #{frames} frames"
    end
  end
end
