# frozen_string_literal: true

require "test_helper"

# A library verb written as game code (RubyCompiler::LIBRARY_GAME_FILES) is walked by the compiler.
# In a game on the old front end it runs as plain Ruby, and Ruby takes a test on a game value
# (`angle < 0`) as true: `self.angle += 360 if angle < 0` would add 360 every time. The build
# stops instead and says the game needs `plain_ruby: :compiled`.
class TestLibraryGameCodeOnTheOldFrontEnd < Minitest::Test
  def old_front_end_turn_game
    VBlank.game("OLDTURN", consoles: %i[gba], plain_ruby: :rewritten) do
      screen :tiled
      image(:ship, "#" => :red) { (["########"] * 8).join("\n") }
      ship = sprite(:ship, at: [10, 10])
      game_loop do
        ship.turn(10)
      end
    end
  end

  def test_a_sprite_turn_in_a_game_on_the_old_front_end_names_the_fix
    error = assert_raises(VBlank::BuildError) { old_front_end_turn_game.program(console: :gba) }

    assert_match(/turn/, error.message)
    assert_match(/plain_ruby: :compiled/, error.message)
  end

  def test_a_sprite_turn_in_a_compiled_game_still_builds
    game = VBlank.game("NEWTURN", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:ship, "#" => :red) { (["########"] * 8).join("\n") }
      ship = sprite(:ship, at: [10, 10])
      game_loop do
        ship.turn(10)
      end
    end

    refute_nil game.program(console: :gba)
  end
end
