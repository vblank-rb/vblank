# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite a scene body makes plays the clip it starts with, whichever clip an earlier pass played.
class TestSpriteClipMadeByScene < Minitest::Test
  include CompiledProgram

  FIXTURE = Ractor.make_shareable(VBlank.root.join("test/fixtures/aseprite/hero.json").to_s)

  # Pass 2 makes the sprite and plays its blink clip (blue first); passes 1 and 3 make it, on its
  # first frame, red.
  def test_the_clip_a_scene_made_sprite_plays_starts_over
    program = compiled_program do
      screen :tiled
      hero = nil
      turn = 0
      func :first do
        hero = sprite :hero, at: [40, 40], from_aseprite: FIXTURE
        hero.play :blink if turn == 2
      end
      game_loop do
        turn += 1
        call :first
      end
    end
    seen = (1..3).map { |pass| game_player.run(program, frames: pass + framework_drawing_lag).screen.pixel(44, 44) }
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))
    blue = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:blue))

    assert_equal [red, blue, red], seen
  end
end
