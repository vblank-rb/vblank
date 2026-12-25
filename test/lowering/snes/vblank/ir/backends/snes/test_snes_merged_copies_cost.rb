# frozen_string_literal: true

require "test_helper"
require "merged_copies_cost_games"

# A method made one routine for all the numbers it is called with makes a pass no longer than the
# build allows it to, measured in the emulator on the Super Nintendo (MergedCopiesCostGames).
class TestSNESMergedCopiesCost < Minitest::Test
  include MergedCopiesCostGames

  def test_a_method_that_reads_its_number_twice = assert_merged_copies_keep_to_their_length(:snes, :read_twice)
  def test_a_method_that_compares_its_number = assert_merged_copies_keep_to_their_length(:snes, :compared)
  def test_a_method_that_hands_its_number_on = assert_merged_copies_keep_to_their_length(:snes, :handed_on)
end
