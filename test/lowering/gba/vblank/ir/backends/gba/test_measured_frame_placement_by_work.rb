# frozen_string_literal: true

require "test_helper"
require "stringio"

# Which code gets the quick memory in a build that measured the game, when the loop's body is big and a frame runs
# little of it, and a routine the loop calls runs a counted loop every frame. The measurement rates the loop by
# what the passes it saw spent in it, and a loop that is mostly code a frame never reaches is worth little for
# its bytes however busy it looked; with room for one, the routine must win (Placement#ranked_by_measured_density).
class TestMeasuredFramePlacementByWork < Minitest::Test
  include EmulatorSupport

  Placement = VBlank::IR::Backends::GBA::Placement

  def setup
    require_emulator!
  end

  private def game(filler: nil, **settings)
    VBlank.game("MFPW", consoles: %i[gba], code: "MFPW", maker: "01", **settings) do
      screen :bitmap
      clear_screen :black
      total = 0
      cold = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      func(:work) do
        total = 0
        repeat(60) { |i| total += i }
      end
      game_loop do
        wait_vblank
        call :work
        if pressed(:select)
          600.times { |n| cold = cold ^ (n + 3) }
        end
        fill_rect 0, 0, 40, 8, :green
      end
    end
  end

  private def built(filler: nil, profile: false) = game(filler: filler).build_rom(out: StringIO.new, err: StringIO.new, profile: profile).built.placement

  # Room for the loop's body and not for `work` as well: what the unfilled build had free, plus the code it kept there.
  private def filler_leaving_room_for_the_loop_or_work
    unfilled = built
    sizes = unfilled.sizes
    unfilled.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(:work) / 2) + unfilled.code_bytes
  end

  def test_the_routine_a_frame_runs_a_counted_loop_in_is_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    placement = built(filler: filler_leaving_room_for_the_loop_or_work, profile: true)

    assert_equal :measurement, placement.chosen_from
    assert_includes placement.funcs, :work
    refute_includes placement.funcs, Placement::FRAME_ROUTINE
  end
end
