# frozen_string_literal: true

require "test_helper"

# `hide` and `show` on a sprite written in game code, on a painted screen and a tiled one.
class TestSpriteHideAndShow < Minitest::Test
  include SharedConstants

  BLOCK = "####\n####\n####\n####"

  private def game(mode, hide_on:, show_on:, frames:)
    VBlank.game("HIDESHOW", consoles: [game_console], plain_ruby: :compiled) do
      screen mode
      image(:box, "#" => :red) { BLOCK }
      clear_screen :white if mode == :bitmap
      hero = sprite :box, at: [50, 50]
      n = var :n, 0
      game_loop do
        wait_vblank
        n += 1
        hero.hide if n == hide_on
        hero.show if n == show_on
        halt if n >= frames
      end
    end
  end

  private def red_at(program) = game_player.run(program.program).screen.pixel(52, 52) == Color.resolve(:red)

  def test_a_hidden_sprite_is_gone_on_a_painted_screen
    assert red_at(game(:bitmap, hide_on: 9, show_on: 99, frames: 4))
    refute red_at(game(:bitmap, hide_on: 2, show_on: 99, frames: 5))
  end

  def test_a_shown_sprite_comes_back_on_a_painted_screen
    assert red_at(game(:bitmap, hide_on: 2, show_on: 4, frames: 7))
  end

  def test_a_hidden_sprite_is_gone_on_a_tiled_screen
    refute red_at(game(:tiled, hide_on: 2, show_on: 99, frames: 6 + framework_drawing_lag))
  end

  def test_a_shown_sprite_comes_back_on_a_tiled_screen
    assert red_at(game(:tiled, hide_on: 2, show_on: 4, frames: 8 + framework_drawing_lag))
  end
end
