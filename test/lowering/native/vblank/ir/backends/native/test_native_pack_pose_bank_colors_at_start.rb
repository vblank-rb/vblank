# frozen_string_literal: true

require "test_helper"
require "pack_pose_bank_colors_at_start_tests"
require "named_console_runs"

# A pose in the bank its frame names, its pack left out, played as C and checked against the
# interpreter on every frame (PackPoseBankColorsAtStartTests in
# test/pack_pose_bank_colors_at_start_tests.rb, which says why these are not in test/all/). The C
# runtime reads the bank each frame names from the file it is handed before the game's first statement.
class TestNativePackPoseBankColorsAtStart < Minitest::Test
  include PackPoseBankColorsAtStartTests

  private def named_console_run = NamedConsoleRuns::Native.new
end
