# frozen_string_literal: true

require "test_helper"
require "heard_with_no_sound_line_tests"

class TestSNESHeardWithNoSoundLine < Minitest::Test
  include HeardWithNoSoundLine

  private def console = :snes
end
