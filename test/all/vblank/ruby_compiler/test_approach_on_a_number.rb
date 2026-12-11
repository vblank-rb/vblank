# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A number a game keeps has `approach`, as PLAIN_RUBY.md says: one step toward the target, never
# past it, and each pass starts from the number the pass before left.
class TestApproachOnANumber < Minitest::Test
  include CompiledProgram

  def test_a_kept_number_approaches_its_target_a_step_each_pass
    program = compiled_program do
      screen :bitmap
      fading = 100
      game_loop do
        fading = fading.approach(0, 30)
        fill_rect fading, 0, 4, 4, :white
      end
    end
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))
    # 100 goes 70, 40, 10, then 0 and stays.
    [[1, 70], [3, 10], [5, 0]].each do |frames, x|
      screen = game_player.run(program, frames: frames).screen
      assert_equal white, screen.pixel(x, 0), "after #{frames} passes the box is at #{x}"
    end
  end
end
