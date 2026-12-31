# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# Which code gets the console's quick memory when the game loop's body is large and mostly code a
# frame never reaches, and a light has rows to work out. The rows are a routine the build wrote
# with no lines of the program in it, so its work is read off the verb that made it
# (Placement#generated_routine_work), and they are worked out only when the light moves or changes
# size. With room for one, the rows of a light the frame moves must win, and the rows of a light it
# leaves still must not.
class TestFramePlacementForLightRows < Minitest::Test
  include CompiledProgram
  Placement = VBlank::IR::Backends::GBA::Placement

  LIGHT_ROWS = :__light_rows

  private def program_with_light(cold_statements: 600, filler: nil, moved: :in_loop)
    program = compiled_program do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 40, dark: 75
      step = 0
      cold = 0
      once_a_frame { light.move_to 100 + (step & 31), 80 } if moved == :once_a_frame
      light.shape { |_row| [80, 100 + (frames_since_power_on & 31)] } if moved == :by_frame_count
      list :filler, capacity: filler, width: :byte, fast: true if filler
      if moved == :by_waiting_handler
        timer(:clock, per_second: 4).on_tick do
          light.move_to 100 + (step & 31), 80
          wait_vblank
        end
      end
      func(:poke) { cold += 1 }
      game_loop do
        step += 1
        light.move_to 100 + (step & 31), 80 if moved == :in_loop
        call :poke if moved == :by_raw_instructions
        if pressed(:select)
          cold_statements.times { |n| cold = cold ^ (n + 3) }
        end
      end
    end
    moved == :by_raw_instructions ? with_raw_instruction(program, in_func: :poke) : program
  end

  # Raw instructions are the tree's own to hold: the plain Ruby this file builds cannot ask for one.
  private def with_raw_instruction(program, in_func:)
    changed = program.copy
    routine = changed.walk.find { |node| node.kind == :func && node.name == in_func }
    routine << VBlank::IR::Build.raw(GBA::ASM.mov_reg(0, 0))
    changed
  end

  private def lowered(program, **opts)
    backend = GBA.new(**opts)
    backend.lower(program)
    backend
  end

  # Room for the loop's body and not for the light's rows as well, so the build must choose.
  private def room_for_the_loop_or_rows(cold_statements: 600, moved: :in_loop)
    game = { cold_statements: cold_statements, moved: moved }
    sizes = lowered(program_with_light(**game)).iwram_report.sizes
    flat = lowered(program_with_light(**game), fast_code: false)
    room = flat.iwram_report.free_bytes - sizes.fetch(Placement::FRAME_ROUTINE) - (sizes.fetch(LIGHT_ROWS) / 2)
    program_with_light(**game, filler: room)
  end

  def test_the_lights_rows_are_kept_ahead_of_a_loop_body_that_mostly_does_not_run
    funcs = lowered(room_for_the_loop_or_rows).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  # The rows are weighed by the work of the light's own statement, run once a row, so a loop that
  # counts many turns behind a test that rarely passes does not outweigh them.
  def test_the_lights_rows_are_kept_ahead_of_a_loop_that_rarely_runs_a_long_count
    funcs = lowered(room_for_the_loop_or_rows(cold_statements: 2000)).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  # A light nothing in a frame writes has its rows worked out once and kept, so the loop, which runs
  # every frame, takes the room.
  def test_a_still_lights_rows_leave_the_room_to_the_loop
    funcs = lowered(room_for_the_loop_or_rows(moved: :never)).iwram_report.funcs

    assert_includes funcs, Placement::FRAME_ROUTINE
    refute_includes funcs, LIGHT_ROWS
  end

  # A write made in a routine the frame calls counts as one in the loop does.
  def test_a_light_moved_once_a_frame_keeps_its_rows_ahead_of_the_loop
    funcs = lowered(room_for_the_loop_or_rows(moved: :once_a_frame)).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  # A timer's handler that waits runs on the game's own stack, and its writes count the same.
  def test_a_light_moved_by_a_handler_that_waits_keeps_its_rows_ahead_of_the_loop
    funcs = lowered(room_for_the_loop_or_rows(moved: :by_waiting_handler)).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  # The screen moves the count of frames on, with no line of the game that writes it.
  def test_a_light_that_reads_the_count_of_frames_keeps_its_rows_ahead_of_the_loop
    funcs = lowered(room_for_the_loop_or_rows(moved: :by_frame_count)).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end

  # Raw instructions can write anything, so a light beside them is taken as moved.
  def test_a_light_in_a_game_with_raw_instructions_keeps_its_rows_ahead_of_the_loop
    funcs = lowered(room_for_the_loop_or_rows(moved: :by_raw_instructions)).iwram_report.funcs

    assert_includes funcs, LIGHT_ROWS
    refute_includes funcs, Placement::FRAME_ROUTINE
  end
end
