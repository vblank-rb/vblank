# frozen_string_literal: true

require "test_helper"

# A `background` on a painted screen has no layer: its tiles are stamped onto the picture, over
# whatever is painted there. A game can show one beside a screen drawn from tiles, such as a
# title under a tiled field.
module PaintedBackgroundGames
  private def program(&block)
    VBlank.game("SIGN", consoles: [game_console], &block).program(console: game_console)
  end

  # A painted title with a striped sign, and a field drawn from tiles of one color, up from the
  # third pass. With +back:+ the title comes up again on the sixth. +halting_on:+ is the last pass.
  private def scene_sign_game(halting_on:, tear_free: false, back: false)
    program do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:sand, "#" => :yellow) { (["########"] * 8).join("\n") }
      tiles :sign, "#" => :stripe
      tiles :ground, "#" => :sand
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
        screen :bitmap, tear_free: tear_free
        background :sign, tiles: :sign, map: ["#" * 8] * 8
        fill_rect 100, 100, 8, 8, :green
      end
      scene :field do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 5 && back
        halt if pass >= halting_on
      end
    end
  end

  # The sign put up as the game starts, on a painted screen, and a field drawn from tiles that
  # shows a sprite, up from the third pass. The sign is every screen's, so the field shows it too.
  private def setup_sign_game(halting_on:)
    program do
      screen :bitmap
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :sign, "#" => :stripe
      background :sign, tiles: :sign, map: ["#" * 8] * 8
      fill_rect 100, 100, 8, 8, :green
      mode = var :mode, 0
      pass = var :pass, 0
      scene :title do
      end
      scene :field do
        screen :tiled
        sprite :hero, at: [80, 80]
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        pass += 1
        mode = 1 if pass == 2
        halt if pass >= halting_on
      end
    end
  end
end

class TestPaintedBackground < Minitest::Test
  include PaintedBackgroundGames

  RED = VBlank::Graphics::Color.resolve(:red)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  YELLOW = VBlank::Graphics::Color.resolve(:yellow)

  def test_a_painted_scenes_background_is_on_its_picture
    assert_title(game_player.run(scene_sign_game(halting_on: 2)))
  end

  def test_a_painted_scenes_background_on_a_tear_free_screen_is_on_its_picture
    assert_title(game_player.run(scene_sign_game(halting_on: 2, tear_free: true)))
  end

  def test_the_painted_scene_shows_its_background_again_after_the_tiled_one
    assert_title(game_player.run(scene_sign_game(halting_on: 8, back: true)))
  end

  def test_a_background_put_up_at_the_start_is_on_the_painted_screen
    assert_title(game_player.run(setup_sign_game(halting_on: 2)))
  end

  def test_the_background_put_up_at_the_start_shows_on_the_tiled_screen_too
    i = game_player.run(setup_sign_game(halting_on: 6))

    assert_equal RED, i.screen.pixel(1, 1)
    assert_equal BLUE, i.screen.pixel(5, 1)
    assert_equal GREEN, i.screen.pixel(81, 81), "the field's sprite"
  end

  def test_the_tiled_field_shows_its_own_background_and_not_the_sign
    assert_equal YELLOW, game_player.run(scene_sign_game(halting_on: 4)).screen.pixel(5, 1)
  end

  # The sign's stripes, and the square painted beside it.
  private def assert_title(run)
    assert_equal RED, run.screen.pixel(1, 1)
    assert_equal BLUE, run.screen.pixel(5, 1)
    assert_equal RED, run.screen.pixel(57, 57)
    assert_equal GREEN, run.screen.pixel(101, 101)
  end
end
