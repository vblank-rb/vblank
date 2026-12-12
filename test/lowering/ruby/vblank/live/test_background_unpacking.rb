# frozen_string_literal: true

require "test_helper"
require "vblank/live"

# A shell's unpacking played in a Ractor of its own (Live::BackgroundUnpacking). On the Ruby run
# alone: it plays the unpacking as Ruby whatever run it is in.
class TestBackgroundUnpacking < Minitest::Test
  BackgroundUnpacking = VBlank::Live::BackgroundUnpacking
  NAMES = VBlank::Original::ShellFacts::UnpackingNames.new(bytes: "bytes", finished: "finished", fault_kind: "fault_kind")

  # The unpacking plays in no Ractor of its own. In Ruby 4.1.0-preview2 a second Ractor makes every
  # first call of a method copy the whole call-cache table of its class, so a routine of thousands
  # of methods took gigabytes of memory in seconds and never gave them back (a pure Ruby
  # reproduction of 12000 methods took 9.6 GB). The source here raises the number of Ractors alive
  # as it is made, which is where the game's Ruby is run.
  def test_an_unpacking_starts_no_ractor_of_its_own
    before = Ractor.count
    failed = assert_raises(ArgumentError) { BackgroundUnpacking.new("raise ArgumentError, Ractor.count.to_s", "", NAMES) }

    assert_equal before, failed.message.to_i
  end

  # An unpacking whose game cannot be made stops with the error it stopped with in its Ractor: its
  # class, its words, and the line of the unpacking's Ruby it came from.
  def test_an_unpacking_that_fails_in_its_ractor_raises_what_failed
    failed = assert_raises(TypeError) { BackgroundUnpacking.new("raise TypeError, 'the routine broke'", "", NAMES) }

    assert_match "the routine broke", failed.message
    assert_match "(the game, as Ruby):1", failed.backtrace.first
  end

  # Running out of stack in the Ractor is said as itself. Ruby keeps one error for it, already
  # caused by another, and raising it as the Ractor's cause made a circle of causes Ruby refused.
  def test_an_unpacking_that_runs_out_of_stack_says_so
    failed = assert_raises(SystemStackError) { BackgroundUnpacking.new("def self.deeper(n) = deeper(n + 1) + 1\ndeeper(0)", "", NAMES) }

    assert_match "stack level too deep", failed.message
  end
end
