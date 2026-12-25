# frozen_string_literal: true

require "test_helper"
require "merged_copies_cost_games"

# A method made one routine for all the numbers it is called with makes a pass no longer than the
# build allows it to, measured in the emulator on the Game Boy Advance (MergedCopiesCostGames), and
# stays as its copies where it would.
class TestGBAMergedCopiesCost < Minitest::Test
  include MergedCopiesCostGames

  def test_a_long_method_that_reads_its_number_once = assert_merged_copies_keep_to_their_length(:gba, :read_once)

  # A number read from a variable takes this console longer beside a line's other work than it does
  # the rest, and a list read at one much longer (Console::Description#variable_read_nodes).
  def test_a_method_that_compares_its_number_is_built_for_each = assert_copies_stay_apart(:gba, :compared)
  def test_a_method_that_reads_a_list_at_its_number_is_built_for_each = assert_copies_stay_apart(:gba, :handed_on)

  # The copies of all the levels would never fit the quick memory, but those of the level being
  # played do.
  def test_the_copies_of_one_level_are_not_weighed_with_those_of_every_level = assert_copies_stay_apart(:gba, :one_level_a_pass)
end
