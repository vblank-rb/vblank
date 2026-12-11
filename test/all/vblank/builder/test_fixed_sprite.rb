# frozen_string_literal: true

require "test_helper"

# A sprite declared `fixed: true` stays where the game put it while the tiled camera and
# `shake_screen` move every other sprite and the backgrounds, as the letters of `draw_text` do.
class TestFixedSprite < Minitest::Test
  GREEN = VBlank::Graphics::Color.resolve(:green)
  WHITE = VBlank::Graphics::Color.resolve(:white)

  private def program(&block)
    VBlank.game("FIXEDSPRITE", consoles: [game_console], plain_ruby: :compiled, &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # A green sprite at (100, 60) and a white one at (100, 100), the white one fixed when
  # +fixed+; every frame the game loop moves the view (+movement+ is :camera) or shakes it once
  # (:shake).
  private def two_sprites(fixed:, movement: nil)
    program do
      screen :tiled
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      background :field, tiles: :ground, map: (["#" * 32] * 20)
      image(:mover, "#" => :green) { (["########"] * 8).join("\n") }
      image(:clock, "#" => :white) { (["########"] * 8).join("\n") }
      sprite :mover, at: [100, 60]
      sprite :clock, at: [100, 100], fixed: fixed
      frame = var :frame, 0
      game_loop do
        frame += 1
        camera 3, 0 if movement == :camera
        shake_screen intensity: 4, frames: 6 if movement == :shake && frame == 1
      end
    end
  end

  # The left edge of the first pixel of +color+ on row +y+, or nil.
  private def left_edge(screen, color, y)
    (0...240).find { |x| screen.pixel(x, y) == color }
  end

  private def corners(prog, frames:)
    screen = game_player.run(prog, frames: frames).screen
    [left_edge(screen, GREEN, 62), left_edge(screen, WHITE, 102)]
  end

  def test_the_camera_moves_every_sprite_but_a_fixed_one
    assert_equal [97, 97], corners(two_sprites(fixed: false, movement: :camera), frames: 4)
    assert_equal [97, 100], corners(two_sprites(fixed: true, movement: :camera), frames: 4)
  end

  def test_a_shake_moves_every_sprite_but_a_fixed_one
    plain = corners(two_sprites(fixed: false, movement: :shake), frames: 3)
    fixed = corners(two_sprites(fixed: true, movement: :shake), frames: 3)

    refute_equal 100, plain.first, "the shake moves the sprite"
    assert_equal plain.first, fixed.first, "a fixed sprite beside it does not change the other"
    assert_equal 100, fixed.last, "the fixed sprite stays where the game put it"
    refute_equal 100, plain.last, "without the setting the shake moves it too"
  end

  def test_fixed_must_be_true_or_false
    error = assert_raises(ArgumentError) { two_sprites(fixed: :yes) }

    assert_match "fixed:", error.message
  end

  def test_a_fixed_sprite_on_a_painted_screen_is_refused
    error = assert_raises(ArgumentError) do
      program do
        screen :bitmap
        image(:clock, "#" => :white) { (["########"] * 8).join("\n") }
        sprite :clock, at: [100, 100], fixed: true
      end
    end

    assert_match "screen :tiled", error.message
  end
end
