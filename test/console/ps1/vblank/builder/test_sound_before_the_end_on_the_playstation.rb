# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_sound_before_the_end"

# The games that run off their end on a sound driver, whose own sounds are held to the end of the
# pass (the games of every console are in test/all/vblank/builder/test_sound_before_the_end.rb).
class TestSoundBeforeTheEndOnThePlayStation < Minitest::Test
  include SoundBeforeTheEndGames

  SoundBeforeTheEndTests.define_in(self, SoundBeforeTheEndGames::DRIVER_GAMES)
end
