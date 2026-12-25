# frozen_string_literal: true

require "test_helper"

# What a change from a painted screen back to tiles puts up again, where the Advance shows more
# than the Color can: two backgrounds at once, and a status bar in a game with a painted screen.
class TestBackgroundBeforeItsLineOnTheAdvance < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  def test_a_painted_menu_puts_up_again_only_what_has_been_put_up
    screen = game_player.run(game.program(console: :gba), frames: 32).screen

    assert_equal VBlank::Graphics::Color.resolve(:black), screen.pixel(40, 40), "the routine's background is not up"
    assert_equal VBlank::Graphics::Color.resolve(:blue), screen.pixel(40, 104), "the game block's background is up"
  end

  # The first scene's own background brings the bar up, its line never having run. The menu takes
  # the display, and the room after it has no background of its own.
  def test_a_status_bar_a_background_brought_up_is_there_after_a_painted_menu
    screen = game_player.run(bar_game.program(console: :gba), frames: 32).screen

    assert_equal VBlank::Graphics::Color.resolve(:blue), screen.pixel(4, 148), "the bar is up again"
  end

  private def bar_game
    VBlank.game("BROUGHTBAR", consoles: [:gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 20], top: screen_height - 16 }
      state = 0
      tick = 0
      scene(:first) do
        screen :tiled
        background :sky, tiles: :t, map: ["aaaa"] * 3
      end
      scene(:menu) { screen :bitmap }
      scene(:room) { screen :tiled }
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 2 if tick == 16
        call({ 0 => :first, 1 => :menu, 2 => :room }, number: state)
        call :raise_bar if tick == 1000
      end
    end
  end

  private def game
    VBlank.game("TWOBG", consoles: [:gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      background :ground, tiles: :t, map: ([" " * 20] * 12) + (["b" * 20] * 6)
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        fill_rect 0, 0, 240, 160, :green
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 0 if tick == 20
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == 1000
      end
    end
  end
end
