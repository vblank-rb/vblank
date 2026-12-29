# frozen_string_literal: true

require "test_helper"
require "differential"
require "shape_games"

# A box turning under `sunlight` on the Advance's cartridge, read back in the emulator: every
# pixel where the interpreter puts it. What the light draws is in ShapeGames::SunlightTests.
class TestSunlightCartridge < Minitest::Test
  include Differential

  def test_a_turned_box_under_a_colored_light_agrees_pass_by_pass
    [2, 4, 7].each do |frame|
      assert_backends_agree_by_passes(turning_box, frame: frame, name: "SUNLIT")
    end
  end

  private def turning_box
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      sunlight from: [3, 4, -2], color: :yellow, everywhere: rgb(4, 4, 12)
      place(:thing) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [3.0, 3.0, -4.0]
      eye.look_at [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      game_loop do
        spin.turn :left, by: 15
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: spin.facing
      end
    end
    builder.finalize_program
    builder.program
  end
end
