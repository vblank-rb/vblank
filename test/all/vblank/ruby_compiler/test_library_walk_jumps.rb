# frozen_string_literal: true

require "test_helper"
require "library_walk_packs"

# `next` and `break` in a block that VBlank's own code gives Ruby's `each_with_index`. Under a test
# the game works out, which side runs is only known as the game plays, so the jump cannot leave the
# round while the build walks on: it is refused in words, never left to skip the rest of the block
# on every pass.
class TestLibraryWalkJumps < Minitest::Test
  def test_next_under_a_test_the_game_works_out_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("NEXTS", consoles: [game_console], plain_ruby: :compiled) do
        uses LibraryWalkPacks::NextUnderPlayedTest
        screen :bitmap
        count = 0
        pick = 0
        game_loop do
          pick = 1 if held(:a)
          count = marks(pick)
        end
      end.checked_program(err: nil, console: game_console)
    end

    assert_match(/`next`/, error.message)
  end

  def test_break_under_a_test_the_game_works_out_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("BREAKS", consoles: [game_console], plain_ruby: :compiled) do
        uses LibraryWalkPacks::BreakUnderPlayedTest
        screen :bitmap
        count = 0
        pick = 0
        game_loop do
          pick = 1 if held(:a)
          count = marks_until(pick)
        end
      end.checked_program(err: nil, console: game_console)
    end

    assert_match(/`break`/, error.message)
  end

  def test_next_under_a_test_setup_settled_leaves_the_round
    game = VBlank.game("KNOWN", consoles: [game_console], plain_ruby: :compiled) do
      uses LibraryWalkPacks::NextUnderKnownTest
      screen :bitmap
      count = 0
      game_loop { count = marks_known }
    end
    player = game_player
    player.run(game.checked_program(err: nil, console: game_console), frames: 2)

    assert_equal 2, player[:count]
  end
end
