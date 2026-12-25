# frozen_string_literal: true

require "test_helper"
require "merged_copies_cost_games"

# A method made one routine for all the numbers it is called with makes a pass no longer than the
# build allows it to, measured in the emulator on the Sega Genesis (MergedCopiesCostGames).
class TestGenesisMergedCopiesCost < Minitest::Test
  include MergedCopiesCostGames

  def test_a_method_that_reads_its_number_twice = assert_merged_copies_keep_to_their_length(:genesis, :read_twice)
  def test_a_method_that_compares_its_number = assert_merged_copies_keep_to_their_length(:genesis, :compared)
  def test_a_method_that_hands_its_number_on = assert_merged_copies_keep_to_their_length(:genesis, :handed_on)

  # Nearly all of the pass is the loop, where the number is read in every round.
  def test_a_method_that_reads_its_number_in_many_unknown_rounds = assert_copies_stay_apart(:genesis, :many_unknown_rounds)
end
