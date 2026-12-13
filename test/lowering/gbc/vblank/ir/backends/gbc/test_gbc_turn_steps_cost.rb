# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a counted loop pays on the Color to read its turn number as a column and a row of a grid,
# `i % 20` and `i / 20` (IR::StepsBesideTurn keeps a column and a row beside the turn instead of
# dividing). A game that lays tiles out in a loop steps a column and a row beside the counter, as
# a Game Boy tile fill does. The SM83 has no divide, so working the two out each turn took the
# four-byte long divide twice.
#
# The budget is counted from the emitted instructions at the machine cycles of Pan Docs ("CPU
# Instruction Set"). The column is a byte proven under 20 and the row a byte proven under 15
# (the row's step is guarded, `row += 1 if row < 14`). A turn's step: LD A,[nn] 4, ADD A,1 2, LD
# [nn],A 4, LD A,[nn] 4, XOR A,128 2 and CP A,n 2 (the signed compare), JR C 3: 21. The wrap, one
# turn in twenty: JR C is not taken, 2, not 3, then LD A,0 2, LD [nn],A 4, the row's guard LD
# A,[nn] 4, XOR 2, CP 2, JR NC 2, and its step LD A,[nn] 4, ADD A,1 2, LD [nn],A 4: 25, which is
# 1.25 a turn. So column and row cost 22.25 a turn together, and the pin is that with 4 cycles
# over for the profiler's rounding, so a version 20 cycles slower fails. The loop is measured
# against one that reads a plain byte variable twice in place of the column and the row, so the
# sum and the loop's own end are the same in both.
#
# The loops are 100 and 200 turns, so each pass fits one frame: a pass that runs past a frame has
# the frame's fixed work (the blank's copies) counted into it a second time, which at 300 turns
# adds about 17 cycles a turn to the stepped loop and not to the plain one.
class TestGBCTurnStepsCost < Minitest::Test
  FEWER_TURNS = 100
  MORE_TURNS = 200
  UNITS_A_FRAME = 154 * 228 * 4
  MOST_CYCLES_A_TURN = 26

  NOTHING_PRESSED = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: STEPS 0x00000000
    starts from: power-on
  TAPE

  private def loop_game(turns, reads_grid)
    VBlank.game("STEPS", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :bitmap
      acc = var :acc, 0
      other = var :other, 0
      game_loop do
        other = 3
        turns.times do |n|
          acc = if reads_grid
                  (acc + (n % 20) + (n / 20)) & 0xFFFF
                else
                  (acc + other + other) & 0xFFFF
                end
        end
      end
    end.program(console: :gbc)
  end

  private def cycles_a_pass(turns, reads_grid)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(loop_game(turns, reads_grid), title: "STEPS")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..40)
    units = result.readings.sum { |reading| reading.awake_share * UNITS_A_FRAME }
    units / result.readings.sum { |reading| reading.passes_ended.to_i } / 4.0
  end

  def test_a_turn_read_as_a_column_and_a_row_costs_the_counted_steps
    each_turn = lambda do |reads_grid|
      (cycles_a_pass(MORE_TURNS, reads_grid) - cycles_a_pass(FEWER_TURNS, reads_grid)) / (MORE_TURNS - FEWER_TURNS)
    end
    extra = each_turn.call(true) - each_turn.call(false)

    assert_operator extra, :<=, MOST_CYCLES_A_TURN, "the column and row cost #{extra.round(1)} cycles a turn"
  end
end
