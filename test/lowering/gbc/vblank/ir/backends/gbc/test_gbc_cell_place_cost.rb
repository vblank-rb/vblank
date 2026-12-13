# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a pass pays on the Color to change a cell of a background at a column and a row a counted
# loop steps (IR::StepsBesideTurn), `field.set_tile i % 20, i / 20, "."`. The column is a byte
# proven under 20 and the row a byte proven under 18 (the row's step is guarded for that), so the
# cell's place is worked out in the game (rt_background_cell_at_hl), with no four-byte numbers
# written for a runtime routine to read (rt_background_cell_taken). A pass whose place is not
# known that way spends about 90 cycles more on each cell.
#
# The budget is the measured cost of a cell with the instructions of the pass counted at the
# machine cycles of Pan Docs ("CPU Instruction Set"), for 100 cells, which fit the first list.
# The pass's side, 175 a cell. The row and its place: LD A,[nn] 4, CP A,32 2, JR NC 2, LD L,A 1,
# LD H,0 2, five ADD HL,HL 10, PUSH HL 4: 25. The column: LD A,[nn] 4, CP A,32 2, JR NC 2, LD E,A
# 1, LD D,0 2, POP HL 3, ADD HL,DE 2, LD DE,nn 3, ADD HL,DE 2: 21. LD BC,nn 3, CALL 6, JR 3: 12.
# Into the first list: LD A,0xFF 2, LD [nn],A 4, the test of a cell shown now, LD A,[nn] 4, DEC A
# 1, JR Z 2: 7, LD A,[nn] 4, CP A,127 2, JR NC 2: 21; then INC A 1, LD [nn],A 4, DEC A 1, PUSH HL
# 4, LD L,A 1, LD H,0 2, two ADD HL,HL 4, LD DE,nn 3, ADD HL,DE 2, POP DE 3, three LD A,r and LD
# [HL+],A 9, LD [HL],B 2, RET 4: 40. That is 119 for the cell, and the loop's end 34 and the
# column's step 22 beside it. That is 175 counted.
#
# The measure is 222 a cell. The 47 beyond the count is MEASURED, not counted: it is the blank's
# writing of the cell (Runtime::Picture#emit_cells_in_fours, which its own test costs at about 25 a
# cell) and the blank's work for the pass once, spread over 100 cells, and I have not counted that
# routine's instructions. Counting it is part of the shadow-map work, which replaces it.
#
# The pin is the measured cost with 4 cycles over for the profiler's rounding. A place not worked
# out in the game spends about 90 cycles more a cell, so it fails.
#
# That game is kept off the shadow of the map (Lowering::Picture#shadow_map?) by a map bigger than
# the grid in a scene never reached, so its cells go the way every game's did before the shadow: the
# first test measures that path, and is the budget it always had. The second test is the same loop
# on the shadow, where the cells are stored straight in (Lowering::Picture#emit_stepped_cells).
class TestGBCCellPlaceCost < Minitest::Test
  UNITS_A_FRAME = 154 * 228 * 4
  CELLS = 100
  PASSES_BETWEEN = 4
  MOST_CYCLES_A_CELL = 226

  NOTHING_PRESSED = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: CELLPLACE 0x00000000
    starts from: power-on
  TAPE

  private def cells_game(set, shadow: false, cells: CELLS)
    off_the_shadow = shadow ? 32 : 64
    VBlank.game("CELLPLACE", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      scene(:never) { background :wide, tiles: :set, map: Array.new(off_the_shadow) { "#" * off_the_shadow } }
      passes = var :passes, 0
      game_loop do
        passes += 1
        if (passes & 3) == 0
          if set
            cells.times { |i| field.set_tile i % 20, i / 20, "." }
          else
            cells.times { |i| passes += 0 }
          end
        end
      end
    end.program(console: :gbc)
  end

  private def cycles_a_pass(set)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(cells_game(set), title: "CELLPLACE")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..70)
    units = result.readings.sum { |reading| reading.awake_share * UNITS_A_FRAME }
    units / result.readings.sum { |reading| reading.passes_ended.to_i } / 4.0
  end

  def test_a_cell_at_a_stepped_column_and_row_takes_the_place_worked_out_in_the_game
    each_cell = (cycles_a_pass(true) - cycles_a_pass(false)) * PASSES_BETWEEN / CELLS

    assert_operator each_cell, :<=, MOST_CYCLES_A_CELL, "a cell cost #{each_cell.round(1)} cycles"
  end

  # On the shadow, the pass is the loop's own instructions, counted from Pan Docs ("CPU Instruction
  # Set", machine cycles at the double speed the game runs at), and the marks it makes
  # (rt_shadow_mark, 45 cycles a call). A cell is LD [HL],B 2, SET 3,H 2, LD [HL],C 2, RES 3,H 2,
  # INC HL 2, LD A,L 1, AND A,31 2, CP A,size 2 and JR NZ 3 (2 on a row's last cell): 18, 359 a row
  # of 20. A row ends with two marks, each PUSH HL 4, an address 3 + 2 (or DEC HL 2), CALL 6, the
  # mark 45 and POP HL 3, then LD C 2, the test for the last row 6 and the step to the next row
  # 3 + 2 + 4: 499. So 20 cells more, one more row, cost 499, which is 24.95 a cell. The test
  # for the last row compares the low byte of HL first, and a row 8 rows before the last has the
  # same low byte (a row is 32 bytes, so the low byte repeats every 8): that row falls through to
  # LD A,H 1, CP A 2 and JR Z not taken 2 where the others took the first JR NZ (3 against 2
  # not taken), 4 cycles more. 180 cells, 9 rows, has one such row. A count of 140 reads 6 cycles
  # over what 499 a row gives, from the seventh row on, and that is not explained: no row before
  # the last shares its low byte there. The pass is
  # read as the game loop's share of the frame it ran in and the runtime's rt_shadow_mark (the
  # profiler's own split by routine); the copies of the rows to video memory are other routines,
  # run in the frames after, and are not in it.
  CELLS_MORE = 120
  ROW_OF_20_CYCLES = 499
  ROWS_MORE = (CELLS_MORE - CELLS) / 20
  MARGIN_CYCLES_A_CELL = 0.1

  # 160 cells, 8 rows, to 180, 9: the ninth row's test matches the first row's low byte, 4 cycles.
  def test_a_row_ending_with_a_low_byte_an_earlier_row_has_costs_four_cycles_more
    more = pass_cycles(cells_game(true, shadow: true, cells: 180))
    fewer = pass_cycles(cells_game(true, shadow: true, cells: 160))

    assert_in_delta ROW_OF_20_CYCLES + 4, more - fewer, MARGIN_CYCLES_A_CELL * 20
  end

  def test_a_cell_of_a_stepped_loop_on_the_shadow_costs_the_stores_and_the_marks_of_its_row
    more = pass_cycles(cells_game(true, shadow: true, cells: CELLS_MORE))
    fewer = pass_cycles(cells_game(true, shadow: true, cells: CELLS))
    each_cell = (more - fewer) / (CELLS_MORE - CELLS).to_f

    assert_in_delta ROW_OF_20_CYCLES * ROWS_MORE / (CELLS_MORE - CELLS).to_f, each_cell, MARGIN_CYCLES_A_CELL,
                    "a cell cost #{each_cell.round(2)} cycles"
  end

  # The pass's own cycles in the frame it ran in: the game loop's and rt_shadow_mark's.
  private def pass_cycles(program)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "CELLPLACE")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..30)
    shares = result.readings.map do |reading|
      (reading.game + reading.runtime).select { |spent| ["the game loop", "rt_shadow_mark"].include?(spent.routine) }.sum(&:share)
    end
    shares.max * UNITS_A_FRAME / 4.0
  end
end
