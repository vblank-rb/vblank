# frozen_string_literal: true

require "test_helper"
require "open3"
require "unpacking_cost_routine"

# What building a data pack's unpacking routine costs a build in work, counted in objects and never
# seconds (see "A speed check counts work" in .claude/rules/testing.md). A big port's routine is
# compiled in one long build, so what the compiler keeps for the whole build is walked by every
# collection of garbage in it, and what it makes is paid for on each line.
#
# The routine is test/unpacking_cost_routine.rb: many calls of one long method, each made a routine
# of its own. It is built in a Ruby of its own, where nothing else allocates and nothing else holds
# objects, as test_noise_rung_cost.rb counts.
class TestUnpackingBuildCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s
  TESTS = VBlank.root.join("test").to_s

  # Builds the routine, and after each call made a routine of its own collects garbage and prints
  # the Hashes alive then.
  COUNT_HASHES_ALIVE = <<~SCRIPT
    require "vblank"
    require "vblank/testing"
    require "vblank/testing/in_ractors"
    require "unpacking_cost_routine"
    $alive = []
    VBlank::RubyCompiler::PerFrameVerbs.prepend(Module.new do
      def hoist_into_routine(*given, **options)
        super.tap do
          GC.start
          $alive << ObjectSpace.count_objects[:T_HASH]
        end
      end
    end)
    UnpackingCostRoutine::Build.new.unpacking
    puts $alive.join(" ")
    $stdout.flush
    exit!(0)
  SCRIPT

  # Builds the routine once to warm what is made once, then again, and prints the objects the second
  # build made.
  COUNT_OBJECTS_MADE = <<~SCRIPT
    require "vblank"
    require "vblank/testing"
    require "vblank/testing/in_ractors"
    require "unpacking_cost_routine"
    UnpackingCostRoutine::Build.new.unpacking
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    UnpackingCostRoutine::Build.new.unpacking
    puts GC.stat(:total_allocated_objects) - before
    $stdout.flush
    exit!(0)
  SCRIPT

  # The objects a build of the routine makes. Measured at 363,000 when every build searched the
  # whole program for the player number of a machine that no game line asks for, 336,400 when it
  # does not, and 324,900 when the pass that counts each copy's reads works out the names of a
  # node once instead of twice, and 314,900 when the shape of a call's code is one flat Array of
  # tokens and no Hash for every node; the budget leaves room for a little more than that.
  OBJECTS_MADE_AT_MOST = 330_000

  # The Hashes a routine made of its own keeps alive until the build ends. Measured at 508 each when
  # the build kept the whole tree of what the routine holds (to tell a second call that builds the
  # same code from a new one), and 46 when it keeps a digest of it.
  HASHES_KEPT_PER_ROUTINE_AT_MOST = 100

  def test_a_routine_made_of_a_call_keeps_no_copy_of_its_code_until_the_build_ends
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-I", TESTS, "-e", COUNT_HASHES_ALIVE)

    assert_predicate status, :success?, output
    alive = output.lines.last.split.map(&:to_i)

    assert_equal UnpackingCostRoutine::HOISTED_CALLS, alive.length, "each call is made a routine of its own"
    kept_each = (alive.last - alive.first) / (alive.length - 1)

    assert_operator kept_each, :<=, HASHES_KEPT_PER_ROUTINE_AT_MOST
  end

  def test_a_build_makes_no_more_objects_than_its_work_needs
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-I", TESTS, "-e", COUNT_OBJECTS_MADE)

    assert_predicate status, :success?, output
    assert_operator output.lines.last.to_i, :<=, OBJECTS_MADE_AT_MOST
  end
end
