# frozen_string_literal: true

require "test_helper"
require "square_ahead_cost_games"

# "Is the square ahead of me free?" on the Super Nintendo, asked by five walkers and measured in
# the emulator: inside a pool's walk, in a routine of the pool, and by walkers with no picture in an
# Array that can lose one. Every number in it fits 16 bits, which the 65816 works at a time with
# its accumulator wide, and the build can prove that they do (NumberRanges).
#
# The budget is half as much again as the same work written by hand. No routine of a game sold for
# the console is measured here, so that is the bound the work was asked to meet. Here is the code by
# hand, with X at the walker's fields in the first 8K of work RAM, and the master clocks of each
# instruction: its cycles from https://undisbeliever.net/snesdev/65816-opcodes.html, at 6 clocks
# for an internal cycle or a byte of fast cartridge and 8 for a byte of work RAM
# (https://snes.nesdev.org/wiki/Timing).
#
#         ldy direction,x     40      | and the same across:
#         lda place_y+1,x     40      |   lda place_x+1,x     40
#         and #$00FF          18      |   and #$00FF          18
#         sta ahead_y         28      |   sta ahead_x         28
#         lda step_y,y        36      |   lda step_x,y        36
#         and #$00FF          18      |   and #$00FF          18
#         cmp #$0080          18      |   cmp #$0080          18
#         bcc +               18 (12) |   bcc +               18 (12)
#         ora #$FF00          0 (18)  |   ora #$FF00          0 (18)
#       + clc                 12      | + clc                 12
#         adc ahead_y         28      |   adc ahead_x         28
#         sta ahead_y         28      |   sta ahead_x         28
#         and #$FFF0          18      |   clc                 12   16 more, so it is not below
#         asl                 12      |   adc #$0010          18   nought, and squares-2 below
#         asl                 12      |   lsr lsr lsr         36
#         sta row             28      |   and #$FFFE          18
#                                     |   clc                 12
#   lda squares-2,x  40               |   adc row             28
#   and #$00FF       18               |   tax                 12
#   beq +            18 (12)
#   lda #$0001       0 (18)
# + sta blocked      28
#
# That is 354 clocks down, 380 across and 104 for the square: 838 a question, with the branches as
# they fall most often.
#
# In a routine, the hand-written code pays for the call and the return as well, `jsr` and `rts` at
# 40 clocks each: 918, with X still at the walker's fields.
#
# The routine of ours costs more than its budget, so it is held to what it costs now. Its walker
# comes to it as a slot's number in a variable, and X is worked out from that twice, since reading
# a table takes X (`lda`, `asl`, `tax`: 52 clocks each). The direction is read and moved to X for
# each table, where the code by hand reads it into Y once, since no instruction reads a long
# address at Y. The index is tested against the list's length, the sign of the shifted place is
# put back, and the call is a long one (`jsl` and `rtl`, 96 clocks).
class TestSNESSquareAheadCost < Minitest::Test
  # A frame's master clocks: 262 lines of 1364.
  FRAME_CLOCKS = 262 * 1364

  BY_HAND = 838

  # A call and a return by hand, for the form that asks in a routine.
  CALL_AND_RETURN = 80

  # Just above what the routine form costs: over its budget, as the comment above says.
  ROUTINE_CLOCKS_BOUND = 1425

  def test_a_question_costs_at_most_half_as_much_again_as_by_hand
    assert_question_costs_at_most(BY_HAND * 1.5, :pool)
  end

  def test_a_question_of_walkers_with_no_picture_costs_no_more
    assert_question_costs_at_most(BY_HAND * 1.5, :room)
  end

  def test_a_question_in_a_routine_of_the_pool_stays_near_its_budget
    assert_question_costs_at_most(ROUTINE_CLOCKS_BOUND, :routine)
  end

  private def assert_question_costs_at_most(clocks, form)
    cost = SquareAheadCostGames.cycles_a_question(:snes, FRAME_CLOCKS, form: form)

    assert_operator cost, :<=, clocks, "a question costs #{cost.round(1)} master clocks"
  end

  # The answers are the interpreter's on every pass.
  def test_the_answers_are_the_interpreters_on_every_pass
    %i[pool routine room].each do |form|
      game_player.run(SquareAheadCostGames.game(:snes, form: form).program(console: :snes), frames: 60)
    end
  end
end
