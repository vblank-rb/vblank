# frozen_string_literal: true

require "test_helper"
require "main_volume_tests"

# The main volume, on the Advance: the tests every console with a main volume plays (MainVolumeTests
# in test/main_volume_tests.rb), and a volume given by console. What SOUNDCNT holds is
# test/lowering/gba/vblank/ir/backends/gba/test_gba_main_volume.rb's.
class TestMainVolumeOnTheAdvance < Minitest::Test
  include MainVolumeTests
  include VolumeByConsoleGame

  def test_a_volume_named_for_the_advance_is_played
    audio = volume_by_console_audio(:gba)

    assert_equal [:enabled, 64], audio.first
    assert_includes audio.map(&:first), :beep
  end
end
