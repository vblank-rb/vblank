# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A right side that reads what play changes through a module: it must run as the game plays.

# State a module keeps, which a game changes as it plays. (A constant's Array cannot be used here:
# the test helper freezes each one a test file declares.)
module Changing
  @speeds = [1, 2]
  @kept = []
  class << self
    attr_reader :speeds, :kept

    def reset
      @speeds = [1, 2]
      @kept = []
    end
  end
end

class ModuleReadByAHelper
  def ok(value) = block_given? ? 0 : value
  def speed = block_given? ? 0 : Changing.speeds[0]
  def ask = @got ||= speed
end

class Keeper
  def initialize = Changing.kept << 1
  def five = 5
end

class ObjectKeptByItsInitialize
  def ok(value) = block_given? ? 0 : value
  def ask = @got ||= ok(Keeper.new.five)
end

class TestMemoOfWhatPlayChanges < Minitest::Test
  include RubyAnswers

  # These games change what a module keeps, which only the main Ractor may do.
  runs_on_the_main_ractor!

  def test_state_play_changes_read_by_a_helper
    agrees("state_read_by_a_helper", reads: %i[a], passes: 6) do
      Changing.reset
      speeds = Changing.speeds
      floor = ModuleReadByAHelper.new
      a = 0
      p = 0
      game_loop do
        p += 1
        speeds[0] += 1
        a = floor.ask if p > 2
      end
    end
  end

  def test_an_object_its_initialize_keeps_elsewhere
    agrees("kept_by_its_initialize", reads: %i[a b], passes: 6) do
      Changing.reset
      kept = Changing.kept
      floor = ObjectKeptByItsInitialize.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = floor.ask if p > 2
        b = kept.length
      end
    end
  end
end
