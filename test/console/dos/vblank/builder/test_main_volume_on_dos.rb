# frozen_string_literal: true

require "test_helper"
require "main_volume_tests"

# The main volume, on DOS: the tests every console with a main volume plays (MainVolumeTests in
# test/main_volume_tests.rb). What the AdLib's registers hold is
# test/lowering/dos/vblank/ir/backends/dos/test_dos_main_volume.rb's.
class TestMainVolumeOnDOS < Minitest::Test
  include MainVolumeTests
end
