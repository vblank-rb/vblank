# frozen_string_literal: true

require "test_helper"
require "library_walk_packs"

# `raise` in VBlank's own code. Where the build really reaches it, the build fails with Ruby's own
# error. Under a test the game works out, only the passes where the test holds stop, so a build that
# never reaches that side goes on.
class TestLibraryWalkRaise < Minitest::Test
  def test_raise_under_a_test_the_game_works_out_stops_only_the_passes_that_reach_it
    game = VBlank.game("RAISES", consoles: [game_console], plain_ruby: :compiled) do
      uses LibraryWalkPacks::RaiseUnderPlayedTest
      screen :bitmap
      count = 0
      pick = 0
      game_loop do
        pick += 1 if held(:a)
        count = guarded(pick)
      end
    end
    player = game_player
    player.run(game.checked_program(err: nil, console: game_console), frames: 2)

    assert_equal 0, player[:count]
  end

  def test_raise_under_a_test_the_game_works_out_stops_the_game_where_it_holds
    game = VBlank.game("RAISES", consoles: [game_console], plain_ruby: :compiled) do
      uses LibraryWalkPacks::RaiseUnderPlayedTest
      screen :bitmap
      count = 0
      pick = 5
      game_loop do
        pick += 1 if held(:a)
        count = guarded(pick)
      end
    end
    player = game_player.input_each_frame { |_frame| [:a] }

    error = assert_raises(VBlank::IR::ProgramError) do
      player.run(game.checked_program(err: nil, console: game_console), frames: 4)
    end
    assert_match(/pick out of range/, error.message)
  end

  def test_raise_on_the_path_the_build_takes_fails_the_build
    error = assert_raises(ArgumentError) do
      VBlank.game("RAISES", consoles: [game_console], plain_ruby: :compiled) do
        uses LibraryWalkPacks::RaiseOnTheBuildsPath
        screen :bitmap
        game_loop { always_stops }
      end.checked_program(err: nil, console: game_console)
    end

    assert_match(/always wrong/, error.message)
  end

  # A method written `def name(*, **)` takes its arguments away, as Ruby does, and runs.
  def test_a_method_with_unnamed_splats_runs_and_raises_its_own_error
    error = assert_raises(ArgumentError) do
      VBlank.game("SPLATS", consoles: [game_console], plain_ruby: :compiled) do
        uses LibraryWalkPacks::RefusesWhateverItIsGiven
        screen :bitmap
        game_loop { refuse_anything :ship, 3, at: 5 }
      end.checked_program(err: nil, console: game_console)
    end

    assert_match(/takes nothing/, error.message)
  end
end
