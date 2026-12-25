# frozen_string_literal: true

require "test_helper"

# What a background put up over a painted menu shows on DOS, in a game with tiled screens too. A
# painted screen has no status bar and no background shown alone above its row, so neither one
# stops it, whether its line never ran, ran on the tiles before, or ran over the painted screen.
class TestBackgroundBeforeItsLineOnDOS < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  def test_a_status_bar_does_not_stop_a_background_put_up_over_a_painted_menu
    %i[never tiled over].each { |bar| assert_field_over_menu(painted_bar_game(bar), "bar #{bar}") }
  end

  def test_a_background_shown_alone_does_not_stop_one_put_up_over_a_painted_menu
    %i[never tiled over].each { |strip| assert_field_over_menu(painted_strip_game(strip), "strip #{strip}") }
  end

  # The field fills the screen: above the strip's row, between the strip and the bar, and below
  # the bar's top.
  private def assert_field_over_menu(game, case_name)
    screen = game_player.run(game.program(console: :dos), frames: 14).screen
    red = VBlank::Graphics::Color.resolve(:red)

    [8, 40, 196].each { |y| assert_equal red, screen.pixel(40, y), "#{case_name}, row #{y}" }
  end

  # A painted menu from pass 6 (from the start unless +bar+ is :tiled) whose scene puts the field
  # up over it at pass 8. The status bar's line never runs (:never), or runs at pass 2, on the
  # tiles (:tiled) or over the menu (:over).
  private def painted_bar_game(bar)
    VBlank.game("DOSPAINTBAR", consoles: %i[dos]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 25 }
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 32], top: screen_height - 16 }
      state = bar == :tiled ? 0 : 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        call :raise_field if tick == 8
      end
      game_loop do
        tick += 1
        state = 1 if tick == 6
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_bar if tick == 2 && bar != :never
        call :raise_bar if tick == 1000
      end
    end
  end

  # The same, with a background held above row 32 and shown alone there in the bar's place.
  private def painted_strip_game(strip)
    VBlank.game("DOSPAINTSTRIP", consoles: %i[dos]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 25 }
      func(:raise_strip) { background :strip, tiles: :t, map: ["b" * 20] * 4, above_row: 32, alone: true }
      state = strip == :tiled ? 0 : 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        call :raise_field if tick == 8
      end
      game_loop do
        tick += 1
        state = 1 if tick == 6
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_strip if tick == 2 && strip != :never
        call :raise_strip if tick == 1000
      end
    end
  end
end
