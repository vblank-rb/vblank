# frozen_string_literal: true

require "test_helper"

# Which code gets the console's quick memory when a moving light's rows are worked out every frame and the game
# loop's body is large and mostly code a frame never reaches. The light's rows are a routine the build wrote with no
# lines of the program in it, so its work is read off the verb that made it (Placement#generated_routine_work).
# With room for one, the rows must win.
class TestFramePlacementForLightRows < Minitest::Test
  Placement = VBlank::IR::Backends::GBA::Placement

  LIGHT_ROWS = :__light_rows

  private def program_with_light(cold_statements: 600, filler: nil)
    builder = Builder.new
    builder.instance_eval do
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
          cold_statements.times { |n| cold = cold ^ (n + 3) }
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  private def lowered(program, **opts)
    backend = GBA.new(**opts)
    backend.lower(program)
    backend
  end

  # Room for the loop's body and not for the light's rows as well, so the build must choose.
  private def room_for_the_loop_or_rows
    sizes = lowered(program_with_light).iwram_report.sizes
    flat = lowered(program_with_light, fast_code: false)
    program_with_light(filler: flat.iwram_report.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(LIGHT_ROWS) / 2))
  end

  def test_the_lights_rows_are_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    funcs = lowered(room_for_the_loop_or_rows).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end
end
