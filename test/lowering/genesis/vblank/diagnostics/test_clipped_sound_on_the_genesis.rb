# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on the Genesis. One recording plays at a time there, so no two can add up.
class TestClippedSoundOnTheGenesis < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_one_loud_sound_alone_is_not_reported
    assert_one_loud_sound_alone_is_not_reported(:genesis)
  end
end
