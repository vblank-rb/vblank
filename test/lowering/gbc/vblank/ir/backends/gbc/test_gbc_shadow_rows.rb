# frozen_string_literal: true

require "test_helper"
require "stringio"

# A Color game on the shadow (Lowering::Picture#shadow_map?) does not queue the cells a pass changes
# past the first list. It marks the half row of 16 cells each is in, and the blank copies the marked
# half rows from the shadow to video memory with the console's own copy, after the cells the first
# list holds (Runtime::Picture#emit_shadow_rows_copy). The next pass waits until every marked row
# is copied, so the picture of each pass is the interpreter's.
class TestGBCShadowRows < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Picture = GBC::Runtime::Picture

  # A frame at double speed in the profiler's units, a quarter of an instruction cycle.
  FRAME_UNITS = 154 * 228 * 4
  FRAMES = 24
  CELLS = 300

  def test_cells_changed_past_the_first_list_show_as_the_interpreter_shows_them
    GBC::CheckedRun.new.run(filling_game, frames: FRAMES)
    pass
  end

  # A cell changed in the first list and again past it, and the other way round: the last change
  # stands, as a row copy writes what the shadow holds.
  def test_a_cell_changed_again_past_the_first_list_shows_the_last_change
    GBC::CheckedRun.new.run(filling_game(first_cell_again: true), frames: FRAMES)
    pass
  end

  def test_a_cell_shown_now_between_marked_rows_shows_the_last_change
    GBC::CheckedRun.new.run(filling_game(first_cell_again: true, now: true), frames: FRAMES)
    pass
  end

  def test_a_bar_filled_past_the_first_list_shows_as_the_interpreter_shows_it
    GBC::CheckedRun.new.run(bar_filling_game, frames: FRAMES)
    pass
  end

  # The far list is where cells go in a game not on the shadow. Its next place stays where an empty
  # list has it on every frame of a game on the shadow, though a pass changes far more cells than
  # the
  # first list holds.
  def test_a_game_on_the_shadow_never_puts_a_cell_in_the_far_list
    rom = built_game(filling_game)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, vars: rom.var_addresses)
    far = rom.built.runtime.fetch(Picture::FAR_CELLS)

    (1..FRAMES).each do |frame|
      reader.step(1)
      next_place = reader.mem8(far) | (reader.mem8(far + 1) << 8)
      assert_equal Picture::FAR_CELLS_AT, next_place, "frame #{frame}: the far list holds cells"
    end
  end

  # The mark: 45 instruction cycles, counted from the instructions (Pan Docs, "CPU Instruction
  # Set"):
  # the half row's number and bit from the cell's place 6 + 5 + 5, the byte's address 3, the bit's
  # mask from its table 9, the byte or'd 7, the flag 6, the return 4.
  MARK_CYCLES = 45

  # A game that fills the screen once, on its twentieth pass, and is profiled from the tenth frame
  # over the
  # frames it takes to be copied in: each routine's cycles are those of that one fill, so the counts
  # below are exact. The cells past the first list's are in rows 6 to 14 of the 20 wide screen, each
  # row two half rows (columns 0 to 15, then 16 to 19).
  FILL_FRAMES = 50
  FILL_PASS = 20
  MARKS = CELLS - Picture::CELLS_KEPT
  HALF_ROWS = 18

  def test_a_cell_past_the_first_list_costs_the_mark
    assert_in_delta MARKS * MARK_CYCLES, routine_cycles(/\Art_shadow_mark\z/), MARKS * 0.1
  end

  # Setting up a half row's copy is 69 instruction cycles, counted from the instructions: the place
  # in video memory and in the shadow 40, the banks 14, the colours' source 4, the two calls 12 and
  # the return 4.
  HALF_ROW_CYCLES = 69

  def test_a_marked_half_row_costs_its_setup
    assert_in_delta HALF_ROWS * HALF_ROW_CYCLES, routine_cycles(/\Art_shadow_half_row\z/), HALF_ROWS * 0.1
  end

  private def built_game(program) = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "SHADOW")

  private def profiled
    @profiled ||= built_game(filling_game(once: true)).profile(out: StringIO.new, settle: 10, frames: FILL_FRAMES)
  end

  # Instruction cycles the matching runtime routines took over the profiled frames.
  private def routine_cycles(pattern)
    spent = profiled.runtime.select { |part| part.routine.to_s.match?(pattern) }.sum(&:share)
    spent * profiled.frames * FRAME_UNITS / 4
  end

  # CELLS cells from a counted loop, the other tile from the pass before.
  private def filling_game(first_cell_again: false, now: false, once: false)
    tile_now = now
    fills_once = once
    program do
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      passes = var :passes, 0
      column = var :column, 0
      row = var :row, 0
      wanted = var :wanted, 0
      game_loop do
        passes += 1
        column = 0
        row = 0
        wanted = CELLS
        if fills_once
          wanted = 0
          wanted = CELLS if passes == FILL_PASS
        end
        repeat(wanted) do
          if (passes & 1) == 0
            field.set_tile column, row, "."
          else
            field.set_tile column, row, "#"
          end
          column += 1
          if column == 20
            column = 0
            row += 1
          end
        end
        if first_cell_again
          field.set_tile 0, 0, "g", now: tile_now
        end
      end
    end
  end

  # A bar of 18 rows, filled the same way.
  private def bar_filling_game
    program do
      board = status_bar :bar, tiles: :set, map: Array.new(18) { "#" * 20 }, top: 0
      passes = var :passes, 0
      column = var :column, 0
      row = var :row, 0
      game_loop do
        passes += 1
        column = 0
        row = 0
        repeat(CELLS) do
          if (passes & 1) == 0
            board.set_tile column, row, "."
          else
            board.set_tile column, row, "#"
          end
          column += 1
          if column == 20
            column = 0
            row += 1
          end
        end
      end
    end
  end

  private def program(&body)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      instance_exec(&body)
    end
    b.finalize_program
    b.program
  end
end
