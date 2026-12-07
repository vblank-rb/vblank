# frozen_string_literal: true

require "test_helper"
require "loop_cost_games"

# A turn of a loop on the PlayStation, measured in the emulator: a `repeat`, and a game's
# `while i < n` with `i += 1` last, which the build lowers as a counted loop (LoopForm#counted_while).
# The R3000's own way is a count in a register, ADDIU, a compare and a branch with its delay slot
# (psx-spx, "CPU Opcode Encoding"). A count here is kept in a saved register where the body cannot
# reach the game's routines (PS1::Lowering#with_counter_held), so a turn loads nothing from main RAM,
# which has no data cache. The bodies set a variable, `c = 1`, or read a list at the count.
class TestPS1LoopCost < Minitest::Test
  # A frame's CPU cycles at 33.8688 MHz.
  FRAME_CYCLES = 566_122

  # Measured: a repeat 10.4 a turn setting and 22.3 reading with its count in main RAM, 8.7 and 18.3 in
  # a register. A counted while was 21.6 and 35.6 while it was written as it reads (its hidden count
  # kept, `i` loaded to be compared and added to each turn); counted, in a register, 9.9 and 19.0. A
  # search asking each turn whether to `break` or go to its `next` round was 59.9 and 59.8 while a jump
  # set a hidden number the loop's test and the rest of the turn read; 20.8 and 47.7 with a jump that
  # is a branch (the `next` loop is a while that is not counted).
  #
  # A `repeat` working four numbers out from its count each turn (`k * 3 + 1`,
  # `k * 5 + 2`, `k + 7`, `100 - k`, LoopCostGames :repeat_steps): 47.5 a turn; the same rounds written out are
  # 40.5 a round.
  # The loops that set a variable add so few cycles that 32 more turns are inside what the profile's sampling can
  # tell: the same loop read from 8 to 16 a turn between short spans, moving with where the program's code fell,
  # and about 9 between long ones. So these two are measured between 1000 turns and 600.
  #
  # The same four numbers in a Ruby `times` on a plain number (LoopCostGames :steps), which the build writes
  # out once a round while it builds, as a game written out by hand would be: a round costs what the rounds
  # written out cost, and the loop above is slower, so the build never makes a `times` that loop to save room.
  BOUNDS = { repeat_set: 10, repeat_read: 21, while_set: 11, while_read: 21, while_break: 23, while_next: 53,
             repeat_steps: 50, steps: 43 }.freeze

  WIDE_SPAN = %i[repeat_set while_set].freeze

  BOUNDS.each do |loop, bound|
    define_method(:"test_a_turn_of_#{loop}_costs_under_#{bound}_cycles") do
      spans = WIDE_SPAN.include?(loop) ? { more: 1000, fewer: 600 } : {}
      cost = LoopCostGames.cycles_a_turn(:ps1, loop, FRAME_CYCLES, **spans)

      assert_operator cost, :<, bound, "a turn of #{loop} costs #{cost.round(1)} cycles"
    end
  end
end
