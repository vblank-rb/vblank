# frozen_string_literal: true

require "test_helper"

# What a place holds here: a number worked out from a variable.
SetupCopyPoint = Struct.new(:x)

# A number setup works out and keeps, in a game with instructions of its own (`entry`), which can
# write any variable there is (RubyCompiler::SetupWrites). Only the Advance takes them.
class TestSetupCopiesBesideInstructionsCartridge < Minitest::Test
  include EmulatorSupport

  def test_a_number_kept_before_instructions_of_the_games_own_is_the_one_ruby_gave
    rom = VBlank.build("RAWCOPY", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      v = var(:v, 3) # `var`: a number the console holds, so what is worked out from it is too
      point = SetupCopyPoint.new(v + 1)
      row = [v + 2, 2]
      entry { nop }
      v = 9
      game_loop do
        draw_rect_at point.x * 8, 0, 8, 8, :red
        draw_rect_at row[0] * 8, 16, 8, 8, :green
        draw_rect_at v * 8, 32, 8, 8, :red
      end
    end

    played = assert_emulator_loads_rom(rom, frames: 4)
    assert_equal([255, 0, 0], %i[r g b].map { |part| played.pixel(32, 0)[part] })
    assert_equal([0, 255, 0], %i[r g b].map { |part| played.pixel(40, 16)[part] })
    assert_equal([255, 0, 0], %i[r g b].map { |part| played.pixel(72, 32)[part] })
  end
end
