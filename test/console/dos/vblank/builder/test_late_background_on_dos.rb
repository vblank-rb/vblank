# frozen_string_literal: true

require "test_helper"

# A background put up some frames into a DOS game is not on the screen before then, though the view
# is built again while it waits, as a scrolled background's is each pass.
class TestLateBackgroundOnDOS < Minitest::Test
  RED = VBlank::Graphics::Color.resolve(:red)

  def test_a_scrolled_field_does_not_show_a_background_put_up_later
    program = late_background_game

    (1..3).each do |frames|
      assert_equal 0, game_player.run(program, frames: frames).screen.pixel(100, 4), "frame #{frames}"
    end
    assert_equal RED, game_player.run(program, frames: 7).screen.pixel(100, 4), "once put up"
  end

  private def late_background_game
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      image(:brick, "#" => :red) { "########\n" * 8 }
      tiles :bricks, "#" => :brick
      floor = background :floor, tiles: :bricks, map: Array.new(10, "  ") + ["##"]
      4.times { wait_vblank }
      background :late, tiles: :bricks, map: ["#" * 32]
      game_loop { floor.scroll_to 0, 0 }
    end
    b.finalize_program
    b.program
  end
end
