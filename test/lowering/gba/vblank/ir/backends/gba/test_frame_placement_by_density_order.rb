# frozen_string_literal: true

require "test_helper"

# Which routine gets the quick memory when two routines the frame calls both do more work a byte than the frame's own
# body, and there is room for one. The one that does more work a byte must win, not the one the frame reaches first
# (Placement#frame_among).
class TestFramePlacementByDensityOrder < Minitest::Test
  # Bytes the build keeps back that the sizes do not show.
  SLACK = 220

  # +mild+ is called first and is large for the little it repeats; +hot+ is called second and is a counted loop that does far more work a byte.
  private def program_with_two_routines(filler: nil)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :black
      total = 0
      other = 0
      cold = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      func(:mild) do
        repeat(2) { 40.times { |n| other = (other ^ (n + 3)) + 1 } }
      end
      func(:hot) do
        total = 0
        repeat(60) { |i| 20.times { |n| total = (total ^ (i + n)) + 1 } }
      end
      game_loop do
        wait_vblank
        call :mild
        call :hot
        if pressed(:select)
          600.times { |n| cold = cold ^ (n + 3) }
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

  # Room for the big routine and a little more than half the small one, so the small one fits only if it goes
  # first: the big one, taken first, leaves less than the small one needs. The build keeps back SLACK bytes besides.
  private def room_for_one_of_them
    sizes = lowered(program_with_two_routines).iwram_report.sizes
    flat = lowered(program_with_two_routines, fast_code: false)
    program_with_two_routines(filler: flat.iwram_report.free_bytes - sizes.fetch(:mild) - (sizes.fetch(:hot) / 2) + SLACK)
  end

  def test_the_routine_that_does_more_work_a_byte_wins_though_the_frame_reaches_it_second
    funcs = lowered(room_for_one_of_them).iwram_report.funcs

    assert_includes funcs, :hot
  end
end
