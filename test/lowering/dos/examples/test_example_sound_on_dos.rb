# frozen_string_literal: true

require "test_helper"
require "clipping_games"

ShareableConstants.require_file(VBlank.root.join("examples/chip_band").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The examples that play recordings, on DOS: which of them are cut off at the mix's limit.
class TestExampleSoundOnDOS < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_the_chip_band
    assert_example_not_cut_off(ChipBand::GAME, :dos, frames: 600)
  end

  def test_the_piano_is_reported_cut_off
    assert_example_reported_cut_off(Piano, :dos, frames: 700)
  end
end
