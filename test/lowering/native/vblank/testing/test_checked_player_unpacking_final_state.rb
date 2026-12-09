# frozen_string_literal: true

require "test_helper"
require "unpacking_builders"
require "folder_original"

# A port's unpacking played as C is held to the checked run at its end: every variable and every list the
# build's C run left must be what the checked run ended on (Testing::UnpackingPlayedToItsEnd): the same variables and
# lists, and each the same numbers. One number off, or one name the C run's file leaves out, must fail, not just a run
# that ends nowhere near.
#
# The C run's numbers are the real ones. The side that is made wrong is the checked run's, by one number, which is
# the same disagreement a C run holding one wrong number would make.
class TestCheckedPlayerUnpackingFinalState < Minitest::Test
  include FolderOriginal
  include UnpackingBuilders

  # The checked player, with its run's end read one variable or one list item off while the final state is held to
  # it, and not before.
  class OffByOneAtItsEnd < VBlank::Testing::CheckedPlayer
    attr_reader :variable_changed, :list_changed

    def initialize(variable: false, list: false)
      super()
      @variable_off = variable
      @list_off = list
      @held_to_end = false
    end

    def vars
      ended = super
      return ended unless @held_to_end && @variable_off && !ended.empty?

      name = ended.keys.first
      @variable_changed = name
      ended.merge(name => ended.fetch(name) + 1)
    end

    private

    def refuse_final_state_mismatch!(...)
      @held_to_end = true
      super
    ensure
      @held_to_end = false
    end

    def list_items(name)
      items = super
      return items unless @held_to_end && @list_off && @list_changed.nil? && items&.any?

      @list_changed = name
      items.dup.tap { |changed| changed[0] += 1 }
    end
  end

  private def unpacking
    unpacking_builder.data_pack(from: folder_original, version: "1") { |slots| folder_slots(slots) }.unpacking
  end

  def test_an_unpacking_that_ends_as_the_checked_run_did_passes
    unpacking.run_on(VBlank::Testing::CheckedPlayer.new, frames: 8)
  end

  def test_one_variable_the_c_run_holds_another_number_than_the_checked_run_fails
    player = OffByOneAtItsEnd.new(variable: true)

    error = assert_raises(Minitest::Assertion) { unpacking.run_on(player, frames: 8) }
    assert player.variable_changed, "the unpacking has a variable to hold"
    assert_match(/variable #{Regexp.escape(player.variable_changed.to_s)} is/, error.message)
  end

  def test_one_list_item_the_c_run_holds_another_number_than_the_checked_run_fails
    player = OffByOneAtItsEnd.new(list: true)

    error = assert_raises(Minitest::Assertion) { unpacking.run_on(player, frames: 8) }
    assert player.list_changed, "the unpacking has a list to hold"
    assert_match(/list #{Regexp.escape(player.list_changed.to_s)} holds/, error.message)
  end

  # The checked player, with the C run's final state (the file the build's C run wrote) missing one variable or one
  # list, as a C run that never wrote it would leave it. The checked run's own numbers are the real ones here.
  class MissingFromTheCFile < VBlank::Testing::CheckedPlayer
    attr_reader :variable_dropped, :list_dropped

    def initialize(variable: false, list: false)
      super()
      @drop_variable = variable
      @drop_list = list
    end

    private

    def final_state_of_c_run(...)
      ended = super
      if @drop_variable && (name = ended.vars.keys.first)
        @variable_dropped = name
        ended = ended.with(vars: ended.vars.except(name))
      end
      if @drop_list && (name = ended.lists.keys.first)
        @list_dropped = name
        ended = ended.with(lists: ended.lists.except(name))
      end
      ended
    end
  end

  # A variable the C run's file does not hold is not a variable that reads 0: the checked run holds it.
  def test_one_variable_missing_from_the_c_runs_file_fails
    player = MissingFromTheCFile.new(variable: true)

    error = assert_raises(Minitest::Assertion) { unpacking.run_on(player, frames: 8) }
    assert player.variable_dropped, "the unpacking has a variable to drop"
    assert_match(/variable #{Regexp.escape(player.variable_dropped.to_s)}/, error.message)
  end

  def test_one_list_missing_from_the_c_runs_file_fails
    player = MissingFromTheCFile.new(list: true)

    error = assert_raises(Minitest::Assertion) { unpacking.run_on(player, frames: 8) }
    assert player.list_dropped, "the unpacking has a list to drop"
    assert_match(/list #{Regexp.escape(player.list_dropped.to_s)}/, error.message)
  end
end
