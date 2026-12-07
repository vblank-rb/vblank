# frozen_string_literal: true

require "test_helper"

# Which code gets the console's quick memory when the game loop's own body is big and runs little of itself, and a
# routine it calls runs a counted loop every frame. The routine does the frame's work and is a small part of the
# bytes; the loop's body is mostly code a frame never reaches. With room for one, the routine must win, since what
# it saves a frame is what the room is for (Placement#ranked_by_frame_cost).
class TestFramePlacementByWork < Minitest::Test
  Placement = VBlank::IR::Backends::GBA::Placement

  # A loop body with +cold_statements+ lines behind a test that is never true, and `work`, a counted loop a frame
  # runs. +filler+ takes that many bytes of the quick memory first.
  private def program_with_cold_loop(cold_statements: 300, filler: nil)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :black
      total = 0
      cold = 0
      flag = 0
      list :filler, capacity: filler, width: :byte, fast: true if filler
      func(:work) do
        total = 0
        repeat(60) { |i| total += i }
      end
      game_loop do
        wait_vblank
        call :work
        if flag == 7
          cold_statements.times { |n| cold += n + 3 }
        end
        fill_rect 0, 0, 40, 8, :green
      end
    end
    builder.finalize_program
    builder.program
  end

  private def lowered(program)
    backend = GBA.new
    backend.lower(program)
    backend
  end

  # Room for the loop's body and not for `work` as well, so the build must choose.
  private def room_for_the_loop_or_work
    measured = lowered(program_with_cold_loop)
    unmoved = GBA.new(fast_code: false)
    unmoved.lower(program_with_cold_loop)
    sizes = measured.iwram_report.sizes
    program_with_cold_loop(filler: unmoved.iwram_report.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(:work) / 2))
  end

  def test_the_routine_a_frame_runs_a_counted_loop_in_is_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    funcs = lowered(room_for_the_loop_or_work).iwram_report.funcs

    assert_includes funcs, :work
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  def test_the_frame_is_cheaper_for_it_than_with_nothing_moved
    program = room_for_the_loop_or_work
    quick = frame_scanlines(program, fast_code: true)
    cartridge = frame_scanlines(program, fast_code: false)

    assert_operator cartridge / quick, :>, 1.5,
                    "expected a real speed-up, got #{format('%.2fx', cartridge / quick)} (#{cartridge} -> #{quick})"
  end

  def test_a_small_loop_body_is_still_kept_with_the_routine_it_calls
    funcs = lowered(program_with_cold_loop(cold_statements: 0)).iwram_report.funcs

    assert_includes funcs, :work
    assert_includes funcs, Placement::FRAME_ROUTINE
  end

  private def frame_scanlines(program, **opts)
    rom = VBlank::Cartridge::ROM.assemble(GBA.new(**opts).lower(program), title: "SPEED", code: "SPD1", maker: "01")
    require_emulator!
    Tempfile.create(["place", ".gba"]) do |file|
      file.binmode
      rom.write(file.path)
      file.flush
      probe = RubyGBAEmulator.open(file.path)
      reading = Array.new(3) { probe.busy_scanlines(settle: 20) }.min
      probe.close
      return reading
    end
  end
end
