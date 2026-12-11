# frozen_string_literal: true

require "test_helper"
require "stringio"

# Which code gets the quick memory in a build that measured a game whose light moves every frame, when the loop's
# body is big and a frame runs little of it. The light's rows are a routine the build wrote, so the program names no
# such routine; the measurement still saw it, and with room for one, it must win over the loop
# (Placement#placeable_names).
class TestMeasuredLightRowsPlacement < Minitest::Test
  include EmulatorSupport

  Placement = VBlank::IR::Backends::GBA::Placement
  LIGHT_ROWS = :__light_rows

  def setup
    require_emulator!
  end

  private def game(filler: nil)
    VBlank.game("MLRP", consoles: %i[gba], code: "MLRP", maker: "01", plain_ruby: :compiled) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 40, dark: 75
      step = var :step, 0
      cold = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      game_loop do
        step += 1
        light.move_to 100 + (step & 31), 80
        if pressed(:select)
          600.times { |n| cold = cold ^ (n + 3) }
        end
      end
    end
  end

  private def built(filler: nil, profile: false) = game(filler: filler).build_rom(out: StringIO.new, err: StringIO.new, profile: profile).built.placement

  # Room for the loop's body and not for the light's rows as well.
  private def filler_leaving_room_for_the_loop_or_rows
    unfilled = built
    sizes = unfilled.sizes
    unfilled.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(LIGHT_ROWS) / 2) + unfilled.code_bytes
  end

  def test_the_lights_rows_are_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    placement = built(filler: filler_leaving_room_for_the_loop_or_rows, profile: true)

    assert_equal :measurement, placement.chosen_from
    assert_includes placement.funcs, LIGHT_ROWS
    refute_includes placement.funcs, Placement::FRAME_ROUTINE
  end
end
