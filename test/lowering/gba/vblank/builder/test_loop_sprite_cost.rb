# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a sprite costs a frame of the Advance when its line stands in the game loop of a painted
# screen, for one sprite that moves.
#
# The frame boundary rubs it out and paints it, as it does one made in setup, and the line only
# tests whether there is more to do. So it costs what one made in setup does, and the test. Where
# the game paints before the line, the line paints the sprite again.
class TestLoopSpriteCost < Minitest::Test
  include EmulatorSupport

  # What a sprite made in the loop costs over one made in setup, in cycles of a frame.
  CyclesOver = Data.define(:least, :most)

  # Each limit is round what the line adds for an 8x8 sprite. Below the least, the line has not
  # done its work. Above the most, it has done it twice. With one in front, the least is more than
  # the most of the sprite alone, so one in front that was not taken off and put back falls below.
  CYCLES_OVER_SETUP = {
    none: CyclesOver.new(least: 1, most: 50),                      # its test
    whole_fill: CyclesOver.new(least: 1000, most: 2000),           # the sprite saved under and drawn
    part_fill: CyclesOver.new(least: 1200, most: 1900),            # rubbed out, then saved under and drawn
    part_fill_round_test: CyclesOver.new(least: 250, most: 650),   # drawn with nothing saved
    front_part_fill: CyclesOver.new(least: 2200, most: 3400),      # and one in front, off and on again
  }.freeze

  CYCLES_OVER_SETUP.each_key do |paint|
    define_method(:"test_one_that_moves_after_#{paint}") do
      over = CYCLES_OVER_SETUP.fetch(paint)
      in_setup = sprite_cycles(:setup, paint)
      in_loop = sprite_cycles(:loop, paint)

      assert_includes over.least..over.most, in_loop - in_setup, "made in setup #{in_setup} cycles, in the loop #{in_loop}"
    end
  end

  # The cycles of a frame of a game with one 8x8 sprite that moves, made where +made+ says, with
  # +paint+ painted before it in the loop.
  private def sprite_cycles(made, paint)
    require_emulator!
    game = VBlank.game("LOOPCOST", consoles: %i[gba]) do
      screen :bitmap
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      x = 16
      layers :back, :front
      layer(:front) { sprite :dot, at: [200, 100] } if paint == :front_part_fill
      dot = layer(:back) { sprite :dot, at: [16, 16] } if made == :setup
      game_loop do
        x += 1
        x = 16 if x > 100
        fill_rect 0, 0, 240, 160, :blue if paint == :whole_fill
        fill_rect 0, 0, 16, 16, :blue if %i[part_fill part_fill_round_test front_part_fill].include?(paint)
        if paint != :part_fill_round_test || x > 0
          dot = layer(:back) { sprite :dot, at: [16, 16] } if made == :loop
          dot.x = x
        end
      end
    end
    frame_cycles(game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false))
  end
end
