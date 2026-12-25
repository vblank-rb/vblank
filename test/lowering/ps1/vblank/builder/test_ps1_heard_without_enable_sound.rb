# frozen_string_literal: true

require "test_helper"
require "heard_without_enable_sound_tests"

class TestPS1HeardWithoutEnableSound < Minitest::Test
  include HeardWithoutEnableSound

  private def console = :ps1
end
