# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Data class of the game's own with an `initialize` that checks or fills in its members and ends
# with `super`, made and copied with `with` as the game plays, and one that writes its own `with`.
module DataOwnInitialize
  # Members with defaults, and a check that raises for a count below 0.
  Loaded = Data.define(:count, :step, :label) do
    def initialize(count:, step: 2, label: :plain)
      raise ArgumentError, "a count of 0 or more" if count.negative?

      super
    end
  end

  # An `initialize` that changes a member on the way in.
  Raised = Data.define(:level) do
    def initialize(level:) = super(level: level + 100)
  end

  # A `with` of its own that asks Ruby's by `super`.
  Stepped = Data.define(:at) do
    def with(**changes) = super(at: changes.fetch(:at, at) + 1)
  end
end

class TestDataWithItsOwnInitialize < Minitest::Test
  include RubyAnswers

  def test_new_runs_the_initialize_with_defaults_and_places
    agrees("Loaded.new(n), Loaded.new(n, 5), Loaded.new(count: n, label: :x)", reads: %i[a b c], passes: 3, on: COMPILER) do
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        a = DataOwnInitialize::Loaded.new(n).step
        b = DataOwnInitialize::Loaded.new(n, 5).step
        c = DataOwnInitialize::Loaded.new(count: n, label: :x).label == :x ? n : 0
      end
    end
  end

  def test_with_makes_a_copy_by_the_classes_own_initialize
    agrees("raised.with(level: n)", reads: %i[a b], passes: 3, on: COMPILER) do
      n = 0
      a = b = 0
      raised = DataOwnInitialize::Raised.new(level: 1)
      game_loop do
        n += 1
        a = raised.with(level: n).level
        b = raised.with.level
      end
    end
  end

  def test_with_given_a_member_the_check_refuses_stops_as_ruby_does
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled) do
        n = 0
        loaded = DataOwnInitialize::Loaded.new(count: 1)
        game_loop do
          n += 1
          n = loaded.with(count: -1).count
        end
      end
    end

    assert_match(/a count of 0 or more/, error.message)
  end

  def test_a_with_that_asks_rubys_by_super
    agrees("stepped.with(at: n)", reads: %i[a b], passes: 3, on: COMPILER) do
      n = 0
      a = b = 0
      stepped = DataOwnInitialize::Stepped.new(at: 5)
      game_loop do
        n += 1
        a = stepped.with(at: n).at
        b = stepped.with.at
      end
    end
  end
end
