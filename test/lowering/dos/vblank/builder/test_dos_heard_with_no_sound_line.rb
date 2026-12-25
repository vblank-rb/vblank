# frozen_string_literal: true

require "test_helper"
require "heard_with_no_sound_line_tests"

class TestDOSHeardWithNoSoundLine < Minitest::Test
  include HeardWithNoSoundLine

  private def console = :dos

  private def assert_heard(game)
    run = VBlank::IR::Backends::DOS::CheckedRun.new
    run.run(game.program(console: console), frames: FRAMES_PLAYED)

    assert_operator run.loudest_each_frame.drop(FRAMES_PLAYED / 3).max, :>, HEARD_SWING
  end
end
