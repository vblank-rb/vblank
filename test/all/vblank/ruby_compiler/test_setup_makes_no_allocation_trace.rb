# frozen_string_literal: true

require "test_helper"
require "objspace"
require "ruby_answers"

# An object a game's setup makes on a marked line.
class SetupTracingBall
  attr_accessor :x

  def initialize = @x = 0
end

# Setup tells which objects a line made without ObjectSpace's allocation tracing. That tracing
# is one table for the whole process, filled by hooks on every allocation and free, so Ractors
# building games at once started, cleared and stopped it under each other and crashed Ruby ("try
# to mark T_NONE object"). SetupParts watches the constructors the line calls, on its own thread.
class TestSetupMakesNoAllocationTrace < Minitest::Test
  include RubyAnswers

  # ObjectSpace.allocation_sourcefile, which a test calls to look from inside a line, is unsafe
  # off the main Ractor.
  runs_on_the_main_ractor!

  LIBRARY_FILES = Dir[File.join(VBlank.root, "lib", "**", "*.rb")].freeze

  # The cheap guard: no file of the library names the tracing, whatever a test then happens to run.
  def test_no_file_of_the_library_starts_object_allocation_tracing
    tracing = /trace_object_allocations|allocation_sourcefile/
    named = LIBRARY_FILES.select { |file| File.read(file).match?(tracing) }

    assert_empty named, "ObjectSpace allocation tracing is shared by every Ractor and is unsafe: #{named}"
  end

  # The behaviour: a line setup marks runs with no allocation recorded, so nothing it made has a
  # file.
  def test_a_marked_line_runs_with_no_allocation_tracing
    sourcefiles = []
    test = self
    played_game(1, :compiled) do
      first = [SetupTracingBall.new].find { test.note_allocation_file(sourcefiles) }
      part :play
      game_loop { first.x += 1 }
    end

    assert_equal [nil], sourcefiles
  end

  # A game block is plain Ruby, so a call back to the test is the way to look from inside a line.
  def note_allocation_file(sourcefiles)
    sourcefiles << ObjectSpace.allocation_sourcefile(Object.new)
    true
  end

  # A setup that stops inside a marked line ends its watch: the next build is not affected.
  def test_a_setup_that_stops_in_a_marked_line_leaves_the_next_build_unaffected
    assert_raises(StandardError) do
      built_program(:compiled) do
        first = [SetupTracingBall.new].find { raise "setup stops" }
        part :play
        game_loop { first.x += 1 }
      end
    end
    played_game(1, :compiled) do
      second = [SetupTracingBall.new].find { true }
      part :play
      game_loop { second.x += 1 }
    end
  end
end
