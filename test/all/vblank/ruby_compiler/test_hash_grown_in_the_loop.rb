# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A Hash the game's loop makes itself, from a literal or `to_h`, can be given another key: it lives
# only while the pass is built, so Ruby's own work answers, as it does for a scene's dispatch.
class TestHashGrownInTheLoop < Minitest::Test
  include CompiledProgram

  def test_a_key_added_to_a_hash_made_in_the_loop_picks_the_scene
    program = compiled_program do
      screen :bitmap
      scene(:first) { fill_rect 0, 0, 4, 4, :white }
      scene(:second) { fill_rect 8, 0, 4, 4, :white }
      which = var :which, 1
      game_loop do
        scenes = 1.times.to_h { |k| [k, :first] }
        scenes[1] = :second
        call scenes, number: :which
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(8, 0)
    refute_equal white, screen.pixel(0, 0)
  end
end
