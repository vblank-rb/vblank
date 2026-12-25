# frozen_string_literal: true

require "test_helper"
require "clipping_games"

ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The piano, which plays recordings, on the Genesis: nothing is cut off at the mixer's limit.
class TestExampleSoundOnTheGenesis < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_the_piano
    assert_example_not_cut_off(Piano, :genesis, frames: 700)
  end
end
