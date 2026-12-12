# frozen_string_literal: true

require_relative "test_helper"

# A Core nobody destroyed, one a Verifier or a probe let go of. Beetle PSX holds tens of megabytes of
# its own for each console, which Ruby cannot see: the Core is a few small objects. Left to itself the
# collector runs when the objects are many, so a run that plays many games held a console for each.
# The frontend tells the collector what each console holds, so letting Cores go brings a collection
# and its finalizer shuts them.
class TestCoreMemory < Minitest::Test
  CORES = 24
  # Well under CORES: the collector runs while they are made, so only the latest are alive.
  MOST_ALIVE = 12

  def test_cores_nobody_destroyed_are_collected_while_more_are_made
    Dir.mktmpdir do |dir|
      program = HandMadeProgram.write(dir, [0x0800_0000 | 0x4000, 0])
      CORES.times { make_and_drop(program) }

      alive = ObjectSpace.each_object(RubyPS1Emulator::Core).count

      assert_operator alive, :<=, MOST_ALIVE, "#{alive} of #{CORES} consoles were still held, none of them destroyed"
    end
  end

  private def make_and_drop(program)
    core = RubyPS1Emulator::Core.new(program)
    core.run_frame
    nil
  end
end
