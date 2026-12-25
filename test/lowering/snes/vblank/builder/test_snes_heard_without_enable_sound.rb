# frozen_string_literal: true

require "test_helper"
require "heard_without_enable_sound_tests"

class TestSNESHeardWithoutEnableSound < Minitest::Test
  include HeardWithoutEnableSound

  private def console = :snes
end
