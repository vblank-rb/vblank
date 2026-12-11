# frozen_string_literal: true

require "test_helper"

# What a method of a library handle written as game code answers, called above the game's loop: the
# answer Ruby gives, never the handle itself.
class TestLibraryHandleAnswerInSetup < Minitest::Test
  GREEN = VBlank::Graphics::Color.resolve(:green)

  # The field is green where the bar's name is the one it was declared with, and red otherwise.
  private def named_bar_game
    VBlank.game("BARNAMED", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :green_tiles, "#" => :green_art
      tiles :red_tiles, "#" => :red_art
      bar = status_bar :score, tiles: :red_tiles, map: ["#" * 32], top: screen_height - 8
      field_tiles = bar.name == :score ? :green_tiles : :red_tiles
      background :field, tiles: field_tiles, map: Array.new(32) { "#" * 32 }
      game_loop { wait_vblank }
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  def test_a_bars_name_asked_above_the_loop_is_its_name
    screen = game_player.run(named_bar_game, frames: 2).screen

    assert_equal GREEN, screen.pixel(8, 8)
  end
end
