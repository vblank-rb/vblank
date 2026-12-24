# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A number a game keeps has `approach`: one step toward the target, never past it, and each pass
# starts from the number the pass before left.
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

  # The console works in signed 32 bits: the gap here, -4000000000, wraps to 294967296, so the
  # number goes past the end of the range and wraps round, as the same line does on a number the
  # game keeps in a variable.
  def test_a_number_worked_out_while_building_wraps_in_32_bits_as_a_kept_number_does
    program = compiled_program do
      screen :bitmap
      kept = var :kept, 2_000_000_000 # var: a plain number is worked out while building, as `known` is below
      kept = kept.approach(-2_000_000_000, 2_000_000_000)
      game_loop do
        known = 2_000_000_000
        known = known.approach(-2_000_000_000, 2_000_000_000)
        fill_rect 0, 0, 4, 4, :white if known == kept
      end
    end
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, game_player.run(program, frames: 2).screen.pixel(0, 0)
  end
end
