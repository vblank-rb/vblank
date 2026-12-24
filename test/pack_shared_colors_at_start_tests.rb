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
  include PackFirstColorSolidGames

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

  def test_left_out_with_place_zero_a_colour_and_a_tile_taking_turns
    Dir.mktmpdir do |folder|
      from = color_original(folder, PackFirstColorSolidGames::SOLID_SCREEN)
      assert_plays_as_all_in_one(from, named_console_run, solid: true, console: :gbc, turning: true)
    end
  end

  # A told cell written by `set_cell` whose tile takes turns, the banks walked.
  def test_left_out_with_a_told_cell_taking_turns_at_place_zero
    Dir.mktmpdir do |folder|
      from = color_original(folder, screen_with_told_cell(in_map: false))
      built = lambda do |options|
        solid_built(from, screen_with_told_cell(in_map: false), set_cells: [PackFirstColorSolidGames::TOLD_CELL], written: true,
                                                                walked: true, turning: true, options: options)
      end
      assert_left_out_plays_as_all_in_one(named_console_run, console: :gbc, &built)
    end
  end

  private def assert_plays_as_all_in_one(from, player, solid:, console: nil, turning: false)
    assert_left_out_plays_as_all_in_one(player, console: console) do |options|
      shares_pack_built(from, options: options, solid: solid, turning: turning)
    end
  end

  # The block builds the program and its pack file as the options say.
  private def assert_left_out_plays_as_all_in_one(player, console:)
    options = lambda do |out|
      VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: out, console: console)
    end
    whole = yield options.(false)
    left = yield options.(true)
    (2..8).each do |frames|
      a = player.class.new.run(whole.first, frames: frames).screen
      b = player.class.new.hand_file(whole.last).run(left.first, frames: frames).screen
      assert_equal a.to_a, b.to_a, "after #{frames} frames"
    end
  end
end
