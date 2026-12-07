# frozen_string_literal: true

require "test_helper"
require "snapshot_pass_start_tests"

# A comparison of two Advance cartridges lined up by their passes and started after a frame of
# its tape, from the emulator's own snapshot of each console, kept on disk.
class TestSnapshotPassStarts < Minitest::Test
  include SnapshotPassStartTests

  private def console = :gba
end
