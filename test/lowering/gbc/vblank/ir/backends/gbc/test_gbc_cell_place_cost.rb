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

  private def cells_game(set)
    VBlank.game("CELLPLACE", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      passes = var :passes, 0
      game_loop do
        passes += 1
        if (passes & 3) == 0
          if set
            CELLS.times { |i| field.set_tile i % 20, i / 20, "." }
          else
            CELLS.times { |i| passes += 0 }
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
end
