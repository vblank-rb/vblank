# frozen_string_literal: true

require "test_helper"
require "clipping_games"

ShareableConstants.require_file(VBlank.root.join("examples/chip_band").to_s)

# The chip band, which plays recordings, on the Color: nothing is cut off at the mixer's limit.
class TestExampleSoundOnTheColor < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_the_chip_band
    assert_example_not_cut_off(ChipBand::GAME, :gbc, frames: 600)
  end
end
