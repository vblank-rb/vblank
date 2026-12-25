# frozen_string_literal: true

require "test_helper"
require "heard_without_enable_sound_tests"

class TestDOSHeardWithoutEnableSound < Minitest::Test
  include HeardWithoutEnableSound

  private def console = :dos

  private def assert_heard(game)
    run = VBlank::IR::Backends::DOS::CheckedRun.new
    run.run(game.program(console: console), frames: FRAMES_PLAYED)

    assert_operator run.loudest_each_frame.drop(FRAMES_PLAYED / 3).max, :>, HEARD_SWING
  end
end
