# frozen_string_literal: true

require "test_helper"
require "heard_without_enable_sound_tests"

class TestGenesisHeardWithoutEnableSound < Minitest::Test
  include HeardWithoutEnableSound

  private def console = :genesis
end
