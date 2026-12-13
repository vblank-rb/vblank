# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the end of a turn costs a counted loop on the Color when nothing reads its turn number. The
# loop counts the turns left down to nought instead of up to the count, so the end of a turn is
# one subtraction and a test of the zero flag it sets, where counting up is an addition and a
# compare of every byte with the count.
#
# The budget is counted at the machine cycles of Pan Docs ("CPU Instruction Set"). The count of
# 300 is two bytes, kept in quick memory: LD HL,nn 3; LD A,[HL] 2; ADD A,255 2; LD [HL+],A 2;
# LD A,[HL] 2; ADC A,255 2; LD [HL],A 2; then the test of each byte, LD A,[nn] 4, CP A,0 2, and
# JR NZ 3 or 2; second byte LD A,[nn] 4, CP A,0 2; and JP NZ 4: 34 for the end of a turn. The
# body adds one to a game's number of four bytes. Measured on the whole turn the loop costs 55
# cycles counting down and 62 counting up, and the pin sits between, so the count down is what
# holds it.
class TestGBCCountDownCost < Minitest::Test
  UNITS_A_FRAME = 154 * 228 * 4
  FEWER_TURNS = 150
  MORE_TURNS = 300
  MOST_CYCLES_A_TURN = 58

  NOTHING_PRESSED = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: COUNTS 0x00000000
    starts from: power-on
  TAPE

  private def loop_game(turns)
    VBlank.game("COUNTS", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :bitmap
      acc = var :acc, 0
      game_loop do
        turns.times { acc += 1 }
      end
    end.program(console: :gbc)
  end

  private def cycles_a_pass(turns)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(loop_game(turns), title: "COUNTS")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..69)
    units = result.readings.sum { |reading| reading.awake_share * UNITS_A_FRAME }
    units / result.readings.sum { |reading| reading.passes_ended.to_i } / 4.0
  end

  def test_a_turn_of_a_loop_that_nothing_reads_the_number_of_costs_a_count_down
    each_turn = (cycles_a_pass(MORE_TURNS) - cycles_a_pass(FEWER_TURNS)) / (MORE_TURNS - FEWER_TURNS)

    assert_operator each_turn, :<=, MOST_CYCLES_A_TURN, "a turn cost #{each_turn.round(1)} cycles"
  end
end
