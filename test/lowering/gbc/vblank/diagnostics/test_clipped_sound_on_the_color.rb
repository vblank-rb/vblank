# frozen_string_literal: true

require "test_helper"
require "clipping_games"

# Sound cut off on the Game Boy Color, which mixes nothing the framework plays past its top.
class TestClippedSoundOnTheColor < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_one_loud_sound_alone_is_not_reported
    assert_one_loud_sound_alone_is_not_reported(:gbc)
  end
end
