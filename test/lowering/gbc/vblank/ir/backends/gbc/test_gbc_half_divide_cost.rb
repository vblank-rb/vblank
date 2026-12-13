# frozen_string_literal: true

require "test_helper"
require "stringio"

# What dividing a number of two bytes by a written number costs on the Color, a counted loop's turn
# number from 256 to 65535 by 20, say. The four-byte long divide (rt_div32_by_byte) takes the eight
# digits of each of two bytes; the multiply and shift sums the product in A and HL.
#
# The budget is the emitted instructions at the machine cycles of Pan Docs ("CPU Instruction
# Set"), measured as a turn's extra over the same loop with no divide. For 20 over 0 to 299 the
# multiplier is 205, 8 bits with 4 of its lower 7 set, and the shift is 12.
#
# The quotient, 71 cycles in all. The turn number is read whole into BCDE first: LD HL,nn 3, LD
# A,[HL+] 2, LD E,A 1, LD A,[HL] 2, LD D,A 1, RLA 1, SBC A,A 1, LD C,A 1, LD B,A 1: 13. Then
# LD H,D 1, LD L,E 1, XOR A 1: 3. Seven turns of the multiplier's lower bits, each ADD HL,HL 2
# and ADC A,A 1: 21. Four set bits, each ADD HL,DE 2 and ADC A,0 2: 16. Four shifts, each SRL A 2
# and RR H 2: 16. LD D,A 1 and LD E,H 1: 2. Together 13 + 3 + 21 + 16 + 16 + 2 = 71.
#
# The remainder goes on to the quotient times 20 and a subtraction, 24 more, 95 in all: LD B,D, LD
# C,E, LD H,D, LD L,E: 4. Four ADD HL,HL 8 and one ADD HL,DE 2: 10. LD A,C, SUB L, LD E,A, LD
# A,B, SBC H, LD D,A: 6. LD B,0 and LD C,0: 4.
#
# The pins are those with 3 or 4 cycles over for the profiler's rounding, so a version 20 cycles
# slower fails, and they are a long way under the 186 and 195 the four-byte divide took.
class TestGBCHalfDivideCost < Minitest::Test
  ROUNDS = 300
  UNITS_A_FRAME = 154 * 228 * 4
  MOST_CYCLES_A_DIVIDE = 74
  MOST_CYCLES_A_REMAINDER = 99

  NOTHING_PRESSED = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: DIVIDES 0x00000000
    starts from: power-on
  TAPE

  private def loop_game(kind)
    VBlank.game("DIVIDES", consoles: %i[gbc], plain_ruby: :compiled) do
      screen :bitmap
      acc = var :acc, 0
      game_loop do
        ROUNDS.times do |n|
          # A `next` keeps IR::StepsBesideTurn from stepping a column and row for these reads.
          next if acc < 0

          case kind
          when :base then acc = (acc * 3 + n) & 0xFFFF
          when :divide then acc = (acc * 3 + n / 20) & 0xFFFF
          when :remainder then acc = (acc * 3 + n % 20) & 0xFFFF
          end
        end
      end
    end.program(console: :gbc)
  end

  private def cycles_a_pass(kind)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(loop_game(kind), title: "DIVIDES")
    result = rom.profile(out: StringIO.new, tape: NOTHING_PRESSED, frames: 10..69)
    units = result.readings.sum { |reading| reading.awake_share * UNITS_A_FRAME }
    units / result.readings.sum { |reading| reading.passes_ended.to_i } / 4.0
  end

  def test_a_two_byte_number_divided_by_a_written_number_costs_what_the_shift_and_add_sums_to
    base = cycles_a_pass(:base)
    each_round = (cycles_a_pass(:divide) - base) / ROUNDS

    assert_operator each_round, :<=, MOST_CYCLES_A_DIVIDE, "a divide cost #{each_round.round(1)} cycles"
  end

  def test_the_remainder_of_a_two_byte_number_by_a_written_number_costs_what_the_shift_and_add_sums_to
    base = cycles_a_pass(:base)
    each_round = (cycles_a_pass(:remainder) - base) / ROUNDS

    assert_operator each_round, :<=, MOST_CYCLES_A_REMAINDER, "a remainder cost #{each_round.round(1)} cycles"
  end
end
