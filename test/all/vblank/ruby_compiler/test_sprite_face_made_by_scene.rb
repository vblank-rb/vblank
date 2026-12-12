# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite a scene body makes shows the pose it was made with, whichever way an earlier pass
# faced it.
class TestSpriteFaceMadeByScene < Minitest::Test
  include CompiledProgram

  # Pass 2 makes the sprite and turns it up; passes 1 and 3 make it facing right, in red.
  def test_the_way_a_scene_made_sprite_faces_starts_over
    program = compiled_program do
      screen :tiled
      image(:right_art, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:up_art, "#" => :green) { (["#" * 8] * 8).join("\n") }
      hero = nil
      turn = 0
      func :first do
        hero = sprite :hero, at: [8, 16], facing: { right: :right_art, up: :up_art }
        hero.face :up if turn == 2
      end
      game_loop do
        turn += 1
        call :first
      end
    end
    seen = [1, 2, 3].map { |pass| game_player.run(program, frames: pass + framework_drawing_lag).screen.pixel(10, 18) }
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))
    green = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:green))

    assert_equal [red, green, red], seen
  end
end
