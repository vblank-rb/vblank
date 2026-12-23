# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# DOSBox saves no state of the machine, so a DOS program has no snapshot to keep,
# and a probe asked to open from one is told what to do about it.
class TestDOSSnapshotRefusal < Minitest::Test
  private def walker
    VBlank.build("WALKER", console: :dos, out: StringIO.new, err: StringIO.new) do
      x = var :x, 20
      game_loop { x += 1 if held(:right) }
    end
  end

  private def tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: WALKER 0x00000000\nstarts from: power-on\n\n40 right\n")

  def test_a_probe_asked_to_start_from_a_snapshot_is_refused_in_plain_words
    Dir.mktmpdir("vblank-snapshots") do |folder|
      snapshots = VBlank::Playthroughs::SnapshotCache.new(folder)
      refused = assert_raises(ArgumentError) do
        VBlank::Playthroughs::Probe.open(walker, tape: tape, starting_after: 20, snapshots: snapshots).close
      end

      assert_includes refused.message, "cannot save the state of the machine"
      assert_includes refused.message, "remove `snapshots:`"
      assert_empty Dir.children(folder), "nothing was made"
    end
  end
end
