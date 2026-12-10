# frozen_string_literal: true

require "test_helper"

# `fade_out inside:` and `outside:` hold the fade to a rectangle the pack keeps in a field of
# its own (effects/packs/screen_fade.rb), written as game code.
class TestFadeHeldToARectangle < Minitest::Test
  private def faded_picture(frames)
    program = VBlank.game("FADEBOX", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      clear_screen :white
      fill_rect 0, 128, 240, 32, :blue
      step = 0
      game_loop do
        step += 1
        fade_out frames: 6, inside: [0, 0, 240, 128] if step == 2
      end
    end.program(console: :gba)
    game_player.run(program, frames: frames).screen
  end

  def test_fade_out_inside_a_rectangle_darkens_only_the_rectangle
    screen = faded_picture(10)

    assert_equal VBlank::Graphics::Color.resolve(:black), screen.pixel(120, 60), "inside the rectangle"
    assert_equal VBlank::Graphics::Color.resolve(:blue), screen.pixel(120, 140), "outside it"
  end
end
