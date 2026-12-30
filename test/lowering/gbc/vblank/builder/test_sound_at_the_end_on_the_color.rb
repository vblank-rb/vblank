# frozen_string_literal: true

require "test_helper"
require "sound_at_the_end_tests"

# The Color's cartridge of a program that asks for a sound and is over.
class TestSoundAtTheEndOnTheColor < Minitest::Test
  include SoundAtTheEnd

  private def console = :gbc
end
