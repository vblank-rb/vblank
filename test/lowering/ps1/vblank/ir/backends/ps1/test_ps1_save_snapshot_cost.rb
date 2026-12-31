# frozen_string_literal: true

require "test_helper"
require "save_snapshot_cost_games"

# What a save's snapshot of a list costs on the PlayStation, measured in Beetle PSX: a record
# keeping a list of 64 words, 256 bytes, copied into the record's buffer on the pass the save is
# asked (SaveSnapshotCostGames). The R3000 keeps a number lowest byte first (psx-spx, "CPU
# Specifications"), so a slot's bytes are the stage's already, and Runtime::Lists' rt_list_pack
# copies each run of the list's ring, a byte or a word at a time.
class TestPS1SaveSnapshotCost < Minitest::Test
  FRAME_CYCLES = VBlank::Console::PLAYSTATION.cycles_a_frame

  # The budget for the list's 256 bytes: a byte copy is a load, a store and a count, about ten
  # cycles a byte from main memory, with room for the call, the fit test and the measurement. The
  # loop the step stands for is a list_get and a list_set a byte, each with its bounds checked, and
  # over it.
  LIST_CYCLES = 5_000

  def test_a_list_of_64_words_costs_the_save_under_the_budget
    cost = SaveSnapshotCostGames.cycles_a_snapshot(:ps1, FRAME_CYCLES)

    assert_operator cost, :<, LIST_CYCLES, "the list's 256 bytes cost #{cost.round} cycles"
  end
end
