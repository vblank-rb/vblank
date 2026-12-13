# frozen_string_literal: true

require "test_helper"

# A game built on the compiler, kept in a constant as the examples keep theirs, is shareable between Ractors, so a test
# that plays in a Ractor of its own can read it. The tests here play it in one, on every run.
class TestGameInAConstant < Minitest::Test
  # A square that shows from the third pass on.
  GAME = VBlank.game("SHARED", consoles: [VBlank::Testing.console], plain_ruby: :compiled) do
    screen :bitmap
    passes = 0
    game_loop do
      passes += 1
      clear_screen :black
      fill_rect 0, 0, 4, 4, :white if passes > 2
    end
  end

  def test_the_game_is_shareable_between_ractors
    assert Ractor.shareable?(GAME), "a game on the compiler kept in a constant cannot be read from a Ractor"
  end

  def test_the_game_plays_from_the_constant
    early = game_player.run(GAME.program(console: game_console), frames: 2)
    late = game_player.run(GAME.program(console: game_console), frames: 6)
    refute_equal early.screen.pixel(1, 1), late.screen.pixel(1, 1), "the square shows after the second pass"
  end

  def test_each_build_of_the_game_plays_alike
    first = game_player.run(GAME.program(console: game_console), frames: 6).screen.pixel(1, 1)
    again = game_player.run(GAME.program(console: game_console), frames: 6).screen.pixel(1, 1)
    assert_equal first, again
  end
end
