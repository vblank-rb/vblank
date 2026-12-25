# frozen_string_literal: true

require "test_helper"
require "main_volume_tests"

# The Genesis's sound chips have no main volume, so a game for it and another console names a volume
# for the other alone. A volume that reaches the Genesis is refused
# (test/all/vblank/console/test_questions.rb).
class TestMainVolumeOnTheGenesis < Minitest::Test
  include VolumeByConsoleGame

  def test_a_volume_named_for_the_advance_alone_leaves_the_genesis_as_it_is
    audio = volume_by_console_audio(:genesis)

    assert_equal [:enabled], audio.first
    assert_includes audio.map(&:first), :beep
  end
end
