# frozen_string_literal: true

require_relative "test_helper"

# A Core nobody destroyed, one a Verifier or a probe let go of. bsnes holds well over a hundred
# megabytes of its own for each console, which Ruby cannot see: the Core is a few small objects.
# Left to itself the collector runs when the objects are many, so a run that plays many games
# held a console for each until the machine swapped. The frontend tells the collector what each
# console holds, so letting a Core go brings a collection and its finalizer shuts the console.
class TestCoreMemory < Minitest::Test
  include HandMadeCartridge

  CORES = 12
  # Well under CORES: the collector runs while they are made, so only the latest few are alive.
  MOST_ALIVE = 6

  def test_cores_nobody_destroyed_are_collected_while_more_are_made
    Dir.mktmpdir do |dir|
      rom = HandMadeCartridge.write(dir, [0x80, 0xFE])
      CORES.times { make_and_drop(rom) }

      alive = ObjectSpace.each_object(RubySNESEmulator::Core).count

      assert_operator alive, :<=, MOST_ALIVE, "#{alive} of #{CORES} consoles were still held, none of them destroyed"
    end
  end

  private def make_and_drop(rom)
    core = RubySNESEmulator::Core.new(rom)
    core.run_frame
    nil
  end
end
